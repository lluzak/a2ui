# frozen_string_literal: true

RSpec.describe A2ui::Express::Schema do
  subject(:schema) { described_class.new(A2ui.default_format.default_catalog) }

  it "lists a component's own properties before its mixins, with checks last" do
    expect(schema.component("TextField").properties).to eq(%w[label value placeholder variant weight checks])
    expect(schema.component("TextField").checkable).to be(true)
  end

  it "follows refs to tell what a position takes" do
    expect(schema.property_type("Button", "child")).to eq("Child")
    expect(schema.property_type("Column", "children")).to eq("ChildList")
    expect(schema.accepts_number?(schema.property_schema("Text", "weight"))).to be(true)
    expect(schema.accepts_number?(schema.property_schema("Text", "variant"))).to be(false)
  end

  it "reads the protocol's system functions" do
    expect(schema.system_functions.keys).to eq([ "@index" ])
    expect(schema.function_parameters("@index")).to eq([ "offset" ])
  end

  it "refuses two catalogs with one id" do
    catalog = A2ui.default_format.default_catalog

    expect { described_class.all([ catalog, catalog.with_pruning(components: %w[Text]) ]) }
      .to raise_error(A2ui::CatalogError, /share the id/)
  end
end
