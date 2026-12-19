require "a2ui"

RSpec.describe A2ui::Parser do
  subject(:parser) { described_class.new(catalog) }

  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }
  let(:open_tag) { A2ui::Constants::OPEN_TAG }
  let(:close_tag) { A2ui::Constants::CLOSE_TAG }

  let(:messages) do
    [
      { "version" => "v0.9.1",
        "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } },
      { "version" => "v0.9.1",
        "updateComponents" => {
          "surfaceId" => "s1",
          "components" => [ { "id" => "root", "component" => "Text", "text" => "Hello" } ]
        } }
    ]
  end

  def block(payload = messages)
    "#{open_tag}#{JSON.generate(payload)}#{close_tag}"
  end

  describe "#a2ui?" do
    it "detects an opening tag" do
      expect(parser.a2ui?("chatter #{open_tag}[")).to be(true)
    end

    it "requires a closing tag when asked for a complete block" do
      expect(parser.a2ui?("#{open_tag}[", complete: true)).to be(false)
      expect(parser.a2ui?(block, complete: true)).to be(true)
    end

    it "is false for plain prose" do
      expect(parser.a2ui?("just talking")).to be(false)
    end
  end

  describe "#parse" do
    it "returns the messages carried by a block" do
      parts = parser.parse(block)

      expect(parts.size).to eq(1)
      expect(parts.first.messages).to eq(messages)
      expect(parts.first).to be_final
    end

    it "keeps the conversational text that precedes a block" do
      parts = parser.parse("Here is your form.\n#{block}")

      expect(parts.first.text).to eq("Here is your form.")
      expect(parts.first.messages).to eq(messages)
    end

    it "keeps text that follows the last block as its own part" do
      parts = parser.parse("#{block}\nAnything else?")

      expect(parts.map(&:text)).to eq([ "", "Anything else?" ])
      expect(parts.last.messages).to be_nil
    end

    it "handles several blocks in one response" do
      parts = parser.parse("First:\n#{block}\nSecond:\n#{block}")

      expect(parts.size).to eq(2)
      expect(parts.map(&:text)).to eq([ "First:", "Second:" ])
      expect(parts.map(&:messages)).to all(eq(messages))
    end

    it "wraps a single message object in a list" do
      single = messages.first
      parts = parser.parse("#{open_tag}#{JSON.generate(single)}#{close_tag}", validate: false)

      expect(parts.first.messages).to eq([ single ])
    end

    it "strips a Markdown fence the model wrapped the JSON in" do
      fenced = "#{open_tag}\n```json\n#{JSON.generate(messages)}\n```\n#{close_tag}"

      expect(parser.parse(fenced).first.messages).to eq(messages)
    end

    it "does not end a block on a closing tag inside a string value" do
      payload = [
        messages.first,
        { "version" => "v0.9.1",
          "updateComponents" => {
            "surfaceId" => "s1",
            "components" => [ { "id" => "root", "component" => "Text", "text" => "close with #{close_tag}" } ]
          } }
      ]

      expect(parser.parse(block(payload)).first.messages).to eq(payload)
    end

    it "does not end a block on a tag that follows an escaped quote" do
      payload = [
        messages.first,
        { "version" => "v0.9.1",
          "updateComponents" => {
            "surfaceId" => "s1",
            "components" => [ { "id" => "root", "component" => "Text",
                                "text" => %(say \"#{close_tag}\" to close) } ]
          } }
      ]

      expect(parser.parse(block(payload)).first.messages).to eq(payload)
    end

    it "forgives a trailing comma" do
      raw = JSON.generate(messages).sub(/\]\z/, ",]")

      expect(parser.parse("#{open_tag}#{raw}#{close_tag}").first.messages).to eq(messages)
    end

    it "forgives curly quotes" do
      raw = JSON.generate(messages).sub('"Hello"', "“Hello”")

      expect(parser.parse("#{open_tag}#{raw}#{close_tag}").first.messages).to eq(messages)
    end

    it "returns a reply with no block as its text" do
      expect(parser.parse("no ui here")).to eq([ A2ui::ResponsePart.new(text: "no ui here") ])
    end

    it "recovers a payload whose opening tag is missing" do
      response = "Here you go.\n```json\n#{JSON.generate(messages)}\n#{close_tag}\n```"

      expect(parser.parse(response)).to eq([ A2ui::ResponsePart.new(text: "Here you go.", raw: JSON.generate(messages), messages: messages) ])
    end

    it "raises when a block is never closed" do
      expect { parser.parse("#{open_tag}#{JSON.generate(messages)}") }
        .to raise_error(A2ui::CompilationError, /was not closed/)
    end

    it "raises when a block is empty" do
      expect { parser.parse("#{open_tag}#{close_tag}") }.to raise_error(A2ui::CompilationError, /is empty/)
    end

    it "reports invalid JSON as a compilation error" do
      expect { parser.parse("#{open_tag}{not json}#{close_tag}") }
        .to raise_error(A2ui::CompilationError, /Failed to parse A2UI JSON/)
    end

    it "carries the blocks that compiled before the failure" do
      response = "#{block}\n#{open_tag}{not json}#{close_tag}"

      expect { parser.parse(response) }.to raise_error(A2ui::CompilationError) { |error|
        expect(error.partial_results.first.messages).to eq(messages)
        expect(error.raw_content).to eq("{not json}")
      }
    end

    it "rejects a block that does not satisfy the catalog" do
      invalid = [ { "version" => "v0.9.1", "updateComponents" => { "surfaceId" => "s1", "components" => [] } } ]

      expect { parser.parse(block(invalid)) }.to raise_error(A2ui::CompilationError)
    end

    it "can skip validation" do
      invalid = [ { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1" } } ]

      expect(parser.parse(block(invalid), validate: false).first.messages).to eq(invalid)
    end
  end

  describe "#decompile" do
    it "renders messages back into the tagged form the model is asked for" do
      rendered = parser.decompile(messages)

      expect(rendered).to start_with(open_tag)
      expect(rendered).to end_with(close_tag)
      expect(parser.parse(rendered).first.messages).to eq(messages)
    end
  end

  context "with several catalogs" do
    subject(:parser) { described_class.new([ catalog, charts_catalog ]) }

    def block(*components)
      message = { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "components" => components } }
      "<a2ui-json>#{JSON.generate([ message ])}</a2ui-json>"
    end

    it "accepts components that each name their catalog" do
      root = { "id" => "root", "component" => "Gauge", "@catalogId" => charts_catalog.catalog_id, "value" => 1 }

      expect(parser.parse(block(root)).sole.messages.sole.dig("createSurface", "components")).to eq([ root ])
    end

    it "rejects a component its own catalog does not accept" do
      root = { "id" => "root", "component" => "Gauge", "@catalogId" => charts_catalog.catalog_id, "value" => "high" }

      expect { parser.parse(block(root)) }.to raise_error(A2ui::CompilationError, /not a number/)
    end
  end
end
