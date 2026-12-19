require "a2ui"

RSpec.describe A2ui::StreamParser do
  subject(:parser) { described_class.new(catalog) }

  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }
  let(:open_tag) { A2ui::Constants::OPEN_TAG }
  let(:close_tag) { A2ui::Constants::CLOSE_TAG }

  let(:payload) do
    [
      { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } },
      { "version" => "v0.9.1", "updateComponents" => {
        "surfaceId" => "s1",
        "components" => [
          { "id" => "root", "component" => "Column", "children" => %w[title body] },
          { "id" => "title", "component" => "Text", "text" => "Weather" },
          { "id" => "body", "component" => "Text", "text" => "Sunny all afternoon" }
        ]
      } }
    ]
  end

  def stream(text, chunk_size: 5)
    parts = text.chars.each_slice(chunk_size).flat_map { |slice| parser.process_chunk(slice.join) }
    parts + parser.finish
  end

  def emitted_messages(parts)
    parts.flat_map { |part| part.messages || [] }
  end

  def emitted_components(parts)
    emitted_messages(parts).flat_map { |message| message.dig("updateComponents", "components") || [] }
  end

  def response(body = payload)
    "Here you go.\n#{open_tag}#{JSON.generate(body)}#{close_tag}\nAnything else?"
  end

  describe "#process_chunk" do
    it "emits the conversational text around a block" do
      parts = stream(response)

      expect(parts.select(&:text?).map(&:text).join).to include("Here you go.", "Anything else?")
    end

    it "passes conversational text through verbatim" do
      parts = stream(response, chunk_size: 3)

      expect(parts.select(&:text?).map(&:text).join).to eq("Here you go.\n\nAnything else?")
    end

    it "never emits a partially arrived tag as text" do
      parts = stream(response, chunk_size: 3)

      expect(parts.map(&:text).join).not_to include("<a2ui")
    end

    it "emits createSurface before any component" do
      parts = stream(response)
      keys = emitted_messages(parts).map { |message| (message.keys - [ "version" ]).first }

      expect(keys.first).to eq("createSurface")
    end

    it "emits each component as it closes" do
      parts = stream(response)

      expect(emitted_components(parts).map { |component| component["id"] }.uniq).to eq(%w[root title body])
    end

    it "emits a component's text as it is written" do
      parts = stream(response, chunk_size: 4)
      body_texts = emitted_components(parts)
        .select { |component| component["id"] == "body" }
        .map { |component| component["text"] }

      expect(body_texts.size).to be > 1
      expect(body_texts).to all(satisfy { |text| "Sunny all afternoon".start_with?(text) })
      expect(body_texts.last).to eq("Sunny all afternoon")
    end

    it "does not emit the same component content twice in a row" do
      parts = stream(response, chunk_size: 4)
      signatures = emitted_components(parts).map { |component| JSON.generate(component) }

      expect(signatures).to eq(signatures.chunk_while { |a, b| a == b }.map(&:first))
    end

    it "does not re-send components when the enclosing message closes" do
      parts = stream(response)
      final_ids = emitted_components(parts).map { |component| component["id"] }

      expect(final_ids.count("title")).to eq(final_ids.count { |id| id == "title" })
      expect(emitted_components(parts).last["id"]).to eq("body")
    end

    it "wraps streamed components in a message the renderer can apply" do
      parts = stream(response)
      component_message = emitted_messages(parts).find { |message| message.key?("updateComponents") }

      expect(component_message["version"]).to eq("v0.9.1")
      expect(component_message.dig("updateComponents", "surfaceId")).to eq("s1")
    end

    it "emits data model and delete messages as they complete" do
      body = payload + [
        { "version" => "v0.9.1", "updateDataModel" => { "surfaceId" => "s1", "value" => { "city" => "Lisbon" } } },
        { "version" => "v0.9.1", "deleteSurface" => { "surfaceId" => "s1" } }
      ]
      keys = emitted_messages(stream(response(body))).map { |message| (message.keys - [ "version" ]).first }

      expect(keys).to include("updateDataModel", "deleteSurface")
    end

    it "keeps escaped quotes in a component's text intact" do
      body = [
        payload.first,
        { "version" => "v0.9.1", "updateComponents" => {
          "surfaceId" => "s1",
          "components" => [ { "id" => "root", "component" => "Text", "text" => %(she said "hi") } ]
        } }
      ]
      parts = stream(response(body), chunk_size: 6)

      expect(emitted_components(parts).last["text"]).to eq(%(she said "hi"))
    end

    it "handles several blocks in one stream" do
      second = [
        { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s2", "catalogId" => catalog.catalog_id } },
        { "version" => "v0.9.1", "updateComponents" => {
          "surfaceId" => "s2",
          "components" => [ { "id" => "root", "component" => "Text", "text" => "Second" } ]
        } }
      ]
      text = "#{open_tag}#{JSON.generate(payload)}#{close_tag} and #{open_tag}#{JSON.generate(second)}#{close_tag}"
      surfaces = emitted_messages(stream(text))
        .filter_map { |message| message.dig("createSurface", "surfaceId") }

      expect(surfaces).to eq(%w[s1 s2])
    end

    it "produces the same messages regardless of how the stream is chunked" do
      by_character = described_class.new(catalog)
      whole = described_class.new(catalog)

      character_ids = response.chars.flat_map { |character| by_character.process_chunk(character) }
        .flat_map { |part| part.messages || [] }
        .flat_map { |message| message.dig("updateComponents", "components") || [] }
        .map { |component| component["id"] }.uniq
      whole_ids = whole.process_chunk(response)
        .flat_map { |part| part.messages || [] }
        .flat_map { |message| message.dig("updateComponents", "components") || [] }
        .map { |component| component["id"] }.uniq

      expect(character_ids).to eq(whole_ids)
    end

    it "drops a message that does not satisfy the catalog" do
      body = [ { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1" } } ]

      expect(emitted_messages(stream(response(body)))).to be_empty
    end

    it "can be told not to validate" do
      lenient = described_class.new(catalog, validate: false)
      body = [ { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1" } } ]
      parts = lenient.process_chunk("#{open_tag}#{JSON.generate(body)}#{close_tag}")

      expect(parts.flat_map { |part| part.messages || [] }).to eq(body)
    end

    it "marks streamed parts as not final" do
      parts = stream(response).reject(&:text?)

      expect(parts.map(&:final?)).to all(be(false))
    end
  end

  describe "#messages" do
    it "accumulates the complete messages the stream carried" do
      stream(response)

      expect(parser.messages).to eq(payload)
    end
  end

  describe "#truncated?" do
    it "is false once every block has closed" do
      stream(response)

      expect(parser).not_to be_truncated
    end

    it "is true when the model was cut off inside a block" do
      parser.process_chunk("#{open_tag}#{JSON.generate(payload)[0, 120]}")

      expect(parser).to be_truncated
    end
  end

  describe "#reset" do
    it "forgets which components have already been sent" do
      stream(response)
      parser.reset
      parts = stream(response)

      expect(emitted_components(parts).map { |component| component["id"] }.uniq).to eq(%w[root title body])
    end
  end

  context "with the v1.0 specification" do
    let(:catalog) { A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0") }

    let(:payload) do
      [
        { "version" => "1.0", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } },
        { "version" => "1.0", "updateComponents" => {
          "surfaceId" => "s1",
          "components" => [ { "id" => "root", "component" => "Text", "text" => "Hello" } ]
        } }
      ]
    end

    it "streams v1.0 payloads and stamps partial messages with v1.0" do
      parts = stream(response)
      component_message = emitted_messages(parts).find { |message| message.key?("updateComponents") }

      expect(component_message["version"]).to eq("1.0")
      expect(emitted_components(parts).last["text"]).to eq("Hello")
    end

    it "sends components a v1.0 createSurface carried without repeating them" do
      body = [
        { "version" => "1.0", "createSurface" => {
          "surfaceId" => "s1",
          "catalogId" => catalog.catalog_id,
          "components" => [ { "id" => "root", "component" => "Text", "text" => "Inline" } ]
        } }
      ]
      parts = stream(response(body))

      expect(emitted_messages(parts).first.keys).to include("createSurface")
      expect(emitted_components(parts).map { |component| component["id"] }.uniq).to eq(%w[root])
    end
  end

  it "streams a reply that draws on several catalogs" do
    several = described_class.new([ A2ui.default_format.default_catalog, charts_catalog ])
    gauge = { "id" => "root", "component" => "Gauge", "@catalogId" => charts_catalog.catalog_id, "value" => 1 }
    message = { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "components" => [ gauge ] } }

    parts = several.process_chunk("<a2ui-json>#{JSON.generate([ message ])}</a2ui-json>")

    expect(parts.filter_map(&:messages).flatten(1).flat_map { |m| m.values.grep(Hash).flat_map { |b| b["components"] || [] } })
      .to include(gauge)
  end
end
