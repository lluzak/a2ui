# frozen_string_literal: true

RSpec.describe A2ui::Format do
  subject(:format) { described_class.new }

  let(:basic_id) { format.default_catalog.catalog_id }

  describe "defaults" do
    it "speaks v1.0 with the bundled Basic Catalog" do
      expect(format.protocol_version).to eq("1.0")
      expect(format.default_catalog.name).to eq("basic")
    end

    it "hands out a parser and a stream parser for that catalog" do
      expect(format.parser.catalog).to eq(format.default_catalog)
      expect(format.stream_parser.catalog).to eq(format.default_catalog)
    end
  end

  describe "inference" do
    # Lines of JSON, one message each, inside <ui> tags: enough to prove the
    # parser and the prompt go through the format rather than around it.
    let(:lines) do
      Class.new(A2ui::InferenceFormats::Json) do
        def open_tag = "<ui>"
        def close_tag = "</ui>"
        def workflow_rules(_catalog) = "Write one message per line inside <ui>."
        def compile(raw, catalog:) = raw.lines.map { |line| JSON.parse(line) }
      end.new
    end

    it "writes JSON unless told otherwise" do
      expect(format.inference.name).to eq(:json)
    end

    it "parses and prompts in the format it was given" do
      format = described_class.new(inference: lines)
      message = { "version" => "1.0", "deleteSurface" => { "surfaceId" => "s1" } }

      parts = format.parser.parse("Gone. <ui>#{JSON.generate(message)}</ui>")

      expect(parts.map(&:messages).compact).to eq([ [ message ] ])
      expect(format.prompt(role: "You plan trips.")).to include("Write one message per line inside <ui>.")
    end
  end

  describe "#catalog_for" do
    it "trims the catalog to the components an agent may use" do
      catalog = format.catalog_for(components: %w[Card Column Text])

      expect(catalog.component_names.sort).to eq(%w[Card Column Text])
    end

    it "uses a catalog the client and the agent both support" do
      catalog = format.catalog_for(client_capabilities: { "supportedCatalogIds" => [ basic_id ] })

      expect(catalog.catalog_id).to eq(basic_id)
    end

    it "refuses when there is no catalog in common" do
      expect { format.catalog_for(client_capabilities: { "supportedCatalogIds" => [ "acme:other" ] }) }
        .to raise_error(A2ui::CatalogError, /No catalog in common/)
    end

    it "accepts symbol keys from a client, since request metadata varies" do
      catalog = format.catalog_for(client_capabilities: { supportedCatalogIds: [ basic_id ] })

      expect(catalog.catalog_id).to eq(basic_id)
    end
  end

  describe "client-defined components" do
    let(:capabilities) do
      { "inlineCatalogs" => [ { "components" => { "Sparkline" => { "type" => "object" } } } ] }
    end

    it "are refused unless the agent opted in" do
      expect { format.catalog_for(client_capabilities: capabilities) }
        .to raise_error(A2ui::CatalogError, /does not accept them/)
    end

    it "merge into the catalog when it did" do
      opted_in = described_class.new(accepts_inline_catalogs: true)

      expect(opted_in.catalog_for(client_capabilities: capabilities).component_names)
        .to include("Sparkline")
    end

    it "do not leak into the agent's own catalog" do
      opted_in = described_class.new(accepts_inline_catalogs: true)
      opted_in.catalog_for(client_capabilities: capabilities)

      expect(opted_in.default_catalog.component_names).not_to include("Sparkline")
    end
  end

  describe "#prompt" do
    it "teaches the catalog it was configured with" do
      expect(format.prompt(role: "You plan trips.")).to start_with("You plan trips.")
    end

    it "teaches several catalogs together when asked" do
      prompt = format.prompt(role: "x", catalogs: [ format.default_catalog, charts_catalog ])

      expect(prompt).to include(format.default_catalog.catalog_id, charts_catalog.catalog_id, '"Gauge"')
    end

    it "shrinks when the agent is restricted" do
      full = format.prompt(role: "x")
      small = format.prompt(role: "x", components: %w[Card Column Text Button])

      expect(small.length).to be < full.length
    end
  end
end
