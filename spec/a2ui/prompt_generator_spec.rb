# frozen_string_literal: true

RSpec.describe A2ui::PromptGenerator do
  subject(:generator) { described_class.new(catalog) }

  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }

  describe "#generate" do
    it "leads with the role and closes with the examples" do
      prompt = generator.generate(role: "You plan trips.", include_examples: true)

      expect(prompt).to start_with("You plan trips.")
      expect(prompt.index("### Examples:")).to be > prompt.index(A2ui::Constants::SCHEMA_BLOCK_START)
    end

    it "teaches the tags a payload is wrapped in" do
      expect(generator.generate(role: "x"))
        .to include(A2ui::Constants::OPEN_TAG, A2ui::Constants::CLOSE_TAG)
    end

    # The catalog describes these as ISO 8601 while the checker enforces
    # RFC 3339, and models write the difference.
    it "spells out the date format the validator actually accepts" do
      expect(generator.generate(role: "x")).to include("RFC 3339", "2026-08-28T19:00:00Z")
    end

    it "embeds the catalog schema by default" do
      expect(generator.generate(role: "x")).to include(A2ui::Constants::SCHEMA_BLOCK_START)
    end

    it "leaves the schema out when asked" do
      expect(generator.generate(role: "x", include_schema: false))
        .not_to include(A2ui::Constants::SCHEMA_BLOCK_START)
    end

    it "shrinks with the catalog it is given" do
      small = catalog.with_pruning(components: %w[Card Column Text Button])

      expect(described_class.new(small).generate(role: "x").length)
        .to be < generator.generate(role: "x").length
    end

    it "adds host rules after the protocol's own" do
      prompt = generator.generate(role: "x", workflow: "Never ask for a card number.")

      expect(prompt).to match(/Top-Down Component Ordering.*Never ask for a card number/m)
    end

    it "includes UI direction only when given" do
      expect(generator.generate(role: "x", ui: "Warm and plain.")).to include("## UI Description:\nWarm and plain.")
      expect(generator.generate(role: "x")).not_to include("## UI Description:")
    end

    it "leaves examples out by default, since they cost the most tokens" do
      expect(generator.generate(role: "x")).not_to include("### Examples:")
    end
  end

  it "shows every catalog when given several" do
    prompt = described_class.new([ catalog, charts_catalog ]).generate(role: "x")

    expect(prompt).to include(catalog.catalog_id, charts_catalog.catalog_id, '"Gauge"')
  end
end
