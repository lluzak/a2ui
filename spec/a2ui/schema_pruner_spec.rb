require "a2ui"

RSpec.describe A2ui::SchemaPruner do
  let(:catalog_schema) do
    {
      "catalogId" => "example.com:test",
      "components" => {
        "Text" => { "properties" => { "text" => { "type" => "string" } } },
        "Row" => { "properties" => { "children" => { "type" => "array" } } },
        "Button" => { "properties" => { "label" => { "type" => "string" } } }
      },
      "$defs" => {
        "anyComponent" => {
          "oneOf" => [
            { "$ref" => "#/components/Text" },
            { "$ref" => "#/components/Row" },
            { "$ref" => "#/components/Button" }
          ]
        }
      }
    }
  end

  describe ".prune_components" do
    it "keeps only the allowed components" do
      pruned = described_class.prune_components(catalog_schema, %w[Text Row])

      expect(pruned["components"].keys).to eq(%w[Text Row])
    end

    it "narrows the anyComponent union to match" do
      pruned = described_class.prune_components(catalog_schema, %w[Text])

      expect(pruned.dig("$defs", "anyComponent", "oneOf")).to eq([ { "$ref" => "#/components/Text" } ])
    end

    it "leaves the original schema untouched" do
      described_class.prune_components(catalog_schema, %w[Text])

      expect(catalog_schema["components"].keys).to eq(%w[Text Row Button])
    end

    it "returns the schema unchanged when nothing is restricted" do
      expect(described_class.prune_components(catalog_schema, nil)).to equal(catalog_schema)
      expect(described_class.prune_components(catalog_schema, [])).to equal(catalog_schema)
    end

    it "raises when asked for a component the catalog does not define" do
      expect { described_class.prune_components(catalog_schema, %w[Text Carousel]) }
        .to raise_error(A2ui::CatalogError, /Unknown component\(s\) Carousel/)
    end
  end

  describe ".prune_functions" do
    let(:with_functions) do
      catalog_schema.merge("functions" => { "required" => {}, "openUrl" => {} },
        "$defs" => { "anyFunction" => { "oneOf" => [ { "$ref" => "#/functions/required" }, { "$ref" => "#/functions/openUrl" } ] } })
    end

    it "keeps only the allowed functions, in the map and the union" do
      pruned = described_class.prune_functions(with_functions, %w[required])

      expect(pruned["functions"].keys).to eq(%w[required])
      expect(pruned.dig("$defs", "anyFunction", "oneOf")).to eq([ { "$ref" => "#/functions/required" } ])
    end

    it "raises when asked for a function the catalog does not define" do
      expect { described_class.prune_functions(with_functions, %w[confetti]) }
        .to raise_error(A2ui::CatalogError, /Unknown function\(s\) confetti/)
    end
  end

  describe ".prune_messages" do
    let(:message_schema) { A2ui::Specification.for("0.9.1").agent_to_renderer_schema }

    it "keeps only the allowed message branches" do
      pruned = described_class.prune_messages(message_schema, %w[CreateSurfaceMessage UpdateComponentsMessage])

      expect(pruned["oneOf"]).to eq([
        { "$ref" => "#/$defs/CreateSurfaceMessage" },
        { "$ref" => "#/$defs/UpdateComponentsMessage" }
      ])
      expect(pruned["$defs"].keys).to contain_exactly("CreateSurfaceMessage", "UpdateComponentsMessage")
    end

    it "raises when none of the allowed messages exist" do
      expect { described_class.prune_messages(message_schema, %w[SendEmailMessage]) }
        .to raise_error(A2ui::CatalogError, /None of the allowed messages/)
    end
  end

  describe ".prune_common_types" do
    let(:common_types) do
      {
        "$defs" => {
          "Used" => { "$ref" => "#/$defs/AlsoUsed" },
          "AlsoUsed" => { "type" => "string" },
          "Unused" => { "type" => "number" }
        }
      }
    end

    it "keeps definitions reachable from the referencing schemas" do
      referencing = [ { "properties" => { "a" => { "$ref" => "common_types.json#/$defs/Used" } } } ]

      pruned = described_class.prune_common_types(common_types, referencing)

      expect(pruned["$defs"].keys).to contain_exactly("Used", "AlsoUsed")
    end

    it "drops everything when nothing references the shared types" do
      expect(described_class.prune_common_types(common_types, [ {} ])["$defs"]).to be_empty
    end
  end

  describe ".collect_refs" do
    it "finds refs at any depth" do
      document = { "a" => [ { "$ref" => "one" } ], "b" => { "c" => { "$ref" => "two" } } }

      expect(described_class.collect_refs(document).to_a).to contain_exactly("one", "two")
    end
  end
end
