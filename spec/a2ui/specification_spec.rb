require "a2ui"

RSpec.describe A2ui::Specification do
  describe ".for" do
    it "accepts a bare version number" do
      expect(described_class.for("0.9.1").version).to eq("0.9.1")
    end

    it "accepts a v-prefixed version" do
      expect(described_class.for("v1.0").version).to eq("1.0")
    end

    it "memoises one instance per version" do
      expect(described_class.for("0.9.1")).to equal(described_class.for("v0.9.1"))
    end

    it "raises for an unsupported version" do
      expect { described_class.for("0.8") }
        .to raise_error(A2ui::CatalogError, /Unknown A2UI specification version/)
    end
  end

  describe "#protocol_version" do
    it "returns the string that messages carry in their version field" do
      expect(described_class.for("0.9.1").protocol_version).to eq("v0.9.1")
      expect(described_class.for("1.0").protocol_version).to eq("v1.0")
    end
  end

  describe "#agent_to_renderer_schema" do
    it "loads the server-to-client schema for v0.9.1" do
      schema = described_class.for("0.9.1").agent_to_renderer_schema

      expect(schema["$id"]).to end_with("server_to_client.json")
      expect(schema["$defs"].keys).to include("CreateSurfaceMessage", "UpdateComponentsMessage")
    end

    it "loads the agent-to-renderer schema for v1.0" do
      schema = described_class.for("1.0").agent_to_renderer_schema

      expect(schema["$id"]).to end_with("agent_to_renderer.json")
      expect(schema["$defs"].keys).to include("CallRendererFunctionMessage")
    end
  end

  describe "#renderer_to_agent_schema" do
    it "loads the client-to-server schema" do
      schema = described_class.for("0.9.1").renderer_to_agent_schema

      expect(schema["properties"].keys).to include("action", "error")
    end
  end

  describe "#common_types_schema" do
    it "loads the shared type definitions" do
      expect(described_class.for("1.0").common_types_schema["$defs"]).to include("DynamicString")
    end
  end

  describe "#catalog_path" do
    it "points at the bundled basic catalog" do
      path = described_class.for("0.9.1").catalog_path

      expect(File.exist?(path)).to be(true)
      expect(JSON.parse(File.read(path))["catalogId"]).to be_a(String)
    end
  end

  describe "#examples_glob" do
    it "matches the bundled few-shot examples" do
      expect(Dir.glob(described_class.for("0.9.1").examples_glob)).not_to be_empty
    end
  end

  describe "#catalog_rules" do
    it "returns the extra authoring rules when the catalog ships them" do
      expect(described_class.for("0.9.1").catalog_rules).to include("REQUIRED PROPERTIES")
    end

    it "returns an empty string when the catalog has none" do
      expect(described_class.for("1.0").catalog_rules).to eq("")
    end
  end

  describe "#catalog?" do
    it "reports whether a named catalog is bundled" do
      spec = described_class.for("1.0")

      expect(spec.catalog?("basic")).to be(true)
      expect(spec.catalog?("nope")).to be(false)
    end
  end
end
