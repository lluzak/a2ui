# frozen_string_literal: true

RSpec.describe A2ui::Express::Prompt do
  subject(:prompt) { described_class.new(A2ui.default_format.default_catalog) }

  goldens = File.join(A2ui::Specification::ROOT, "conformance/test_data/skills")

  it "writes upstream's rules for the basic catalog" do
    expect(prompt.rules).to eq(File.read(File.join(goldens, "express_base_rules.txt")))
  end

  it "writes upstream's signatures and instructions for the basic catalog" do
    expect("#{prompt.signatures}\n\n## Catalog Instructions\n\n#{prompt.instructions}")
      .to eq(File.read(File.join(goldens, "express_catalog_instructions.txt")))
  end

  it "groups signatures by catalog and says how to name one" do
    both = described_class.new([ A2ui.default_format.default_catalog, charts_catalog ])

    expect(both.rules).to include("16. Several component catalogs are active", "17. When several catalogs define the same")
    expect(both.signatures).to include("# Catalog `#{charts_catalog.catalog_id}`", "• Gauge(value (static))")
  end

  it "teaches only the statements the allowed messages compile from" do
    catalog = A2ui.default_format.default_catalog.with_pruning(messages: %w[DeleteSurfaceMessage])
    rules = described_class.new(catalog).rules

    expect(rules).to include("deleteSurface(")
    expect(rules).not_to include("surface(surfaceId)", "System Functions")
    expect(rules.scan(/^\d+\. /)).to eq([ "1. ", "2. ", "3. ", "4. ", "5. " ])
  end

  it "leaves out what v0.9.1 does not have" do
    rules = described_class.new(A2ui.format(version: "0.9.1").default_catalog).rules

    expect(rules).to include("Event(")
    expect(rules).not_to include("userMessage", "@index", "Only these functions can be called this way")
  end

  it "refuses to teach no catalog" do
    expect { described_class.new([]) }.to raise_error(A2ui::CatalogError, /at least one catalog/)
  end
end
