require "a2ui"

RSpec.describe A2ui::Catalog do
  subject(:catalog) { A2ui::CatalogConfig.bundled(version: version).build(version: version) }

  let(:version) { "0.9.1" }

  describe "#catalog_id" do
    it "returns the id every createSurface message must carry" do
      expect(catalog.catalog_id).to eq("https://a2ui.org/specification/v0_9/catalogs/basic/catalog.json")
    end

    it "raises when the catalog document has no id" do
      headless = described_class.new(
        version: version,
        name: "headless",
        catalog_schema: { "components" => {} },
        message_schema: {},
        common_types_schema: {}
      )

      expect { headless.catalog_id }.to raise_error(A2ui::CatalogError, /missing catalogId/)
    end
  end

  describe "#component_names" do
    it "lists the components the catalog defines" do
      expect(catalog.component_names).to include("Text", "Row", "Button")
    end
  end

  describe "#instructions" do
    it "falls back to the rules shipped beside a v0.9.1 catalog" do
      expect(catalog.instructions).to include("REQUIRED PROPERTIES")
    end

    it "prefers instructions embedded in the catalog document" do
      v1_catalog = A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0")

      expect(v1_catalog.instructions).to include("Catalog Guidelines")
    end
  end

  describe "#cuttable_keys" do
    it "defaults to the keys that are safe to close off mid-stream" do
      expect(catalog.cuttable_keys).to eq(A2ui::Constants::DEFAULT_CUTTABLE_KEYS)
    end

    it "can be overridden per catalog" do
      configured = A2ui::CatalogConfig.bundled(version: version, custom_cuttable_keys: %w[headline])

      expect(configured.build(version: version).cuttable_keys).to eq(%w[headline])
    end
  end

  describe "#with_pruning" do
    it "restricts components and the messages that reference them" do
      pruned = catalog.with_pruning(components: %w[Text], messages: %w[CreateSurfaceMessage UpdateComponentsMessage])

      expect(pruned.component_names).to eq(%w[Text])
      expect(pruned.message_schema["$defs"].keys)
        .to contain_exactly("CreateSurfaceMessage", "UpdateComponentsMessage")
    end

    it "restricts functions" do
      pruned = catalog.with_pruning(functions: %w[required])

      expect(pruned.catalog_schema["functions"].keys).to eq(%w[required])
    end

    it "drops shared types nothing points at any more" do
      pruned = catalog.with_pruning(components: %w[Divider])

      expect(pruned.common_types_schema["$defs"].size).to be < catalog.common_types_schema["$defs"].size
    end

    it "leaves the catalog it was called on alone" do
      catalog.with_pruning(components: %w[Text])

      expect(catalog.component_names.size).to eq(18)
    end
  end

  describe "#merge_components" do
    it "adds client-supplied components on top of the bundled ones" do
      merged = catalog.merge_components({ "Sparkline" => { "type" => "object" } })

      expect(merged.component_names).to include("Text", "Sparkline")
      expect(catalog.component_names).not_to include("Sparkline")
    end
  end

  describe "#merge_functions" do
    it "adds the functions it does not define, and admits calls to them" do
      merged = catalog.merge_functions("percent" => { "type" => "object" }, "required" => { "type" => "null" })

      expect(merged.catalog_schema["functions"]).to include("percent")
      expect(merged.catalog_schema["functions"]["required"]).to eq(catalog.catalog_schema["functions"]["required"])
      expect(merged.catalog_schema.dig("$defs", "anyFunction", "oneOf")).to include("$ref" => "#/functions/percent")
      expect(catalog.catalog_schema["functions"]).not_to include("percent")
    end
  end

  describe "#render_as_llm_instructions" do
    it "wraps the three schemas in the block markers the prompt refers to" do
      rendered = catalog.render_as_llm_instructions

      expect(rendered).to start_with(A2ui::Constants::SCHEMA_BLOCK_START)
      expect(rendered).to end_with(A2ui::Constants::SCHEMA_BLOCK_END)
      expect(rendered).to include("### Agent To Renderer Schema:", "### Common Types Schema:", "### Catalog Schema:")
    end

    it "emits compact JSON so the prompt does not pay for whitespace" do
      expect(catalog.render_as_llm_instructions).not_to include("\n  ")
    end

    it "shrinks when the catalog is pruned" do
      pruned = catalog.with_pruning(components: %w[Text])

      expect(pruned.render_as_llm_instructions.length).to be < catalog.render_as_llm_instructions.length
    end
  end

  describe "#load_examples" do
    it "concatenates the bundled few-shot examples with labelled markers" do
      examples = catalog.load_examples

      expect(examples).to include("---BEGIN scaffold-simple-text---", "---END scaffold-simple-text---")
    end

    it "returns an empty string when the catalog ships no examples" do
      without_examples = A2ui::CatalogConfig.new(
        name: "basic",
        provider: A2ui::CatalogProvider::Bundled.new(version: version)
      ).build(version: version)

      expect(without_examples.load_examples).to eq("")
    end

    it "validates every example when asked to" do
      expect { catalog.load_examples(validate: true) }.not_to raise_error
    end

    it "reports which example is broken" do
      broken = Dir.mktmpdir
      File.write(File.join(broken, "bad.json"), '[{"version": "v0.9.1", "createSurface": {}}]')
      config = A2ui::CatalogConfig.bundled(version: version)
      catalog_with_bad_example = described_class.new(
        version: version,
        name: "basic",
        catalog_schema: config.provider.load,
        message_schema: A2ui::Specification.for(version).agent_to_renderer_schema,
        common_types_schema: A2ui::Specification.for(version).common_types_schema,
        examples_glob: File.join(broken, "*.json")
      )

      expect { catalog_with_bad_example.load_examples(validate: true) }
        .to raise_error(A2ui::CatalogError, /bad\.json is not a valid A2UI payload/)
    end
  end
end
