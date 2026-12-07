require "a2ui"

RSpec.describe A2ui::CatalogConfig do
  describe ".bundled" do
    it "builds a catalog with the version's schemas, examples and rules" do
      catalog = described_class.bundled(version: "0.9.1").build(version: "0.9.1")

      expect(catalog.component_names).to include("Text")
      expect(catalog.message_schema["$defs"]).to include("CreateSurfaceMessage")
      expect(catalog.load_examples).to include("---BEGIN scaffold-simple-text---")
      expect(catalog.instructions).to include("REQUIRED PROPERTIES")
    end
  end

  describe ".from_path" do
    let(:directory) { Dir.mktmpdir }

    it "builds a catalog from a document on disk" do
      path = File.join(directory, "catalog.json")
      File.write(path, JSON.generate(
        "catalogId" => "example.com:design-system",
        "components" => { "Panel" => { "type" => "object" } }
      ))

      catalog = described_class.from_path(name: "design-system", path: path).build(version: "0.9.1")

      expect(catalog.catalog_id).to eq("example.com:design-system")
      expect(catalog.component_names).to eq(%w[Panel])
    end

    it "carries its own examples and instructions through" do
      path = File.join(directory, "catalog.json")
      File.write(path, JSON.generate("catalogId" => "example.com:ds", "components" => {}))
      File.write(File.join(directory, "one.json"), "[]")

      catalog = described_class.from_path(
        name: "ds",
        path: path,
        examples_glob: File.join(directory, "one.json"),
        instructions: "Prefer panels."
      ).build(version: "0.9.1")

      expect(catalog.load_examples).to include("---BEGIN one---")
      expect(catalog.instructions).to eq("Prefer panels.")
    end
  end

  describe ".from_schema" do
    it "builds a catalog from a document already in memory" do
      catalog = described_class.from_schema(
        name: "inline",
        schema: { "catalogId" => "example.com:inline", "components" => {} }
      ).build(version: "1.0")

      expect(catalog.catalog_id).to eq("example.com:inline")
      expect(catalog.version).to eq("1.0")
    end
  end

  describe "#custom_cuttable_keys" do
    it "is passed to the catalog it builds" do
      config = described_class.bundled(version: "0.9.1", custom_cuttable_keys: [ :headline ])

      expect(config.build(version: "0.9.1").cuttable_keys).to eq(%w[headline])
    end
  end
end
