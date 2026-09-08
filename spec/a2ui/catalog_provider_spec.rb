require "a2ui"

RSpec.describe A2ui::CatalogProvider do
  describe described_class::Base do
    it "leaves loading to its subclasses" do
      expect { described_class.new.load }.to raise_error(NotImplementedError, /must implement #load/)
    end
  end

  describe described_class::Bundled do
    it "loads a catalog shipped with the gem" do
      schema = described_class.new(version: "0.9.1").load

      expect(schema["catalogId"]).to be_a(String)
      expect(schema["components"]).to include("Text")
    end

    it "raises for a catalog that is not bundled" do
      expect { described_class.new(version: "1.0", name: "nope").load }
        .to raise_error(A2ui::CatalogError, /No catalog named "nope" is bundled/)
    end
  end

  describe described_class::FileSystem do
    let(:directory) { Dir.mktmpdir }
    let(:path) { File.join(directory, "catalog.json") }

    it "loads a catalog from disk" do
      File.write(path, JSON.generate("catalogId" => "example.com:disk", "components" => {}))

      expect(described_class.new(path).load["catalogId"]).to eq("example.com:disk")
    end

    it "accepts a file:// URI" do
      File.write(path, JSON.generate("catalogId" => "example.com:disk", "components" => {}))

      expect(described_class.new("file://#{path}").path).to eq(path)
    end

    it "raises when the file is missing" do
      expect { described_class.new(path).load }
        .to raise_error(A2ui::CatalogError, /Catalog file not found/)
    end

    it "raises when the file is not valid JSON" do
      File.write(path, "{ not json")

      expect { described_class.new(path).load }
        .to raise_error(A2ui::CatalogError, /is not valid JSON/)
    end
  end

  describe described_class::Inline do
    it "returns the schema it was given" do
      expect(described_class.new("catalogId" => "example.com:inline").load)
        .to eq("catalogId" => "example.com:inline")
    end

    it "copies deeply, so a caller cannot mutate the catalog it handed over" do
      schema = { "components" => { "Text" => { "type" => "object" } } }
      loaded = described_class.new(schema).load

      loaded["components"]["Text"]["type"] = "changed"

      expect(schema.dig("components", "Text", "type")).to eq("object")
    end

    it "raises when handed something that is not a catalog document" do
      expect { described_class.new("catalog.json") }
        .to raise_error(A2ui::CatalogError, /must be a Hash/)
    end
  end
end
