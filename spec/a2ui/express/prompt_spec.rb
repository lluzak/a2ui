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
end
