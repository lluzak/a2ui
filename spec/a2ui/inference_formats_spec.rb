# frozen_string_literal: true

RSpec.describe A2ui::InferenceFormats do
  describe ".for" do
    it "builds a format by name" do
      expect(described_class.for(:json)).to be_a(described_class::Json)
      expect(described_class.for("json")).to be_a(described_class::Json)
    end

    it "passes a format object through" do
      format = described_class::Json.new

      expect(described_class.for(format)).to equal(format)
    end

    it "refuses a name it does not know" do
      expect { described_class.for(:yaml) }.to raise_error(ArgumentError, /expected one of json/)
    end
  end

  describe described_class::Json do
    subject(:format) { described_class.new }

    let(:catalog) { A2ui.default_format.default_catalog }
    let(:messages) { [ { "version" => "1.0", "deleteSurface" => { "surfaceId" => "s1" } } ] }

    it "compiles what it decompiles" do
      expect(format.compile(format.decompile(messages), catalog: catalog)).to eq(messages)
    end

    it "shows the model the catalog's schemas" do
      expect(format.catalog_section(catalog)).to include(A2ui::Constants::SCHEMA_BLOCK_START)
    end
  end

  describe described_class::Express do
    subject(:format) { described_class.new }

    let(:catalog) { A2ui.default_format.default_catalog }

    it "compiles what it decompiles" do
      messages = [ { "version" => "1.0", "deleteSurface" => { "surfaceId" => "s1" } } ]

      expect(format.compile(format.decompile(messages, catalog: catalog), catalog: catalog)).to eq(messages)
    end

    it "teaches the catalog as signatures, with its instructions and examples in Express" do
      prompt = A2ui::PromptGenerator.new(catalog, inference: format).generate(role: "Agent.", include_examples: true)

      expect(prompt).to include("• Card(child (static), weight? (static))", "<a2ui>\nsurface(\"main\")")
      expect(prompt).not_to include("```json", A2ui::Constants::SCHEMA_BLOCK_START, '"version": "1.0"')
    end
  end
end
