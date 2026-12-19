# frozen_string_literal: true

RSpec.describe A2ui::MultiCatalogValidator do
  subject(:validator) { described_class.new([ basic, charts_catalog ]) }

  let(:basic) { A2ui.default_format.default_catalog }

  def surface(*components)
    [ { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "components" => components } } ]
  end

  def component(id, type, catalog, **properties)
    { "id" => id, "component" => type, "@catalogId" => catalog.catalog_id }.merge(properties.transform_keys(&:to_s))
  end

  it "checks each component against the catalog it names" do
    messages = surface(component("root", "Column", basic, children: %w[gauge]),
      component("gauge", "Gauge", charts_catalog, value: 0.5))

    expect(validator.validate!(messages)).to eq(messages)
  end

  it "accepts a call into another catalog" do
    call = { "@call" => "percent", "catalogId" => charts_catalog.catalog_id, "args" => { "value" => 0.5 } }

    expect(validator.validate(surface(component("root", "Text", basic, text: call)))).to be_empty
  end

  it "reports a component at its place in the message, not in its catalog's share" do
    messages = surface(component("root", "Column", basic, children: %w[gauge]),
      component("gauge", "Gauge", charts_catalog, value: "half"))

    detail = validator.validate(messages).first
    expect(detail.path).to eq("0.createSurface.components.1.value")
    expect(detail.message).to include("/components/1/value")
  end

  it "checks references across catalogs" do
    messages = surface(component("root", "Column", basic, children: %w[missing]))

    expect { validator.validate!(messages) }.to raise_error(A2ui::ValidationError, /missing/)
  end

  it "refuses a component that names no catalog on a surface without one" do
    messages = surface({ "id" => "root", "component" => "Gauge", "value" => 1 })

    expect(validator.validate(messages).sole.message).to include("names no @catalogId")
  end

  it "refuses a catalog it was not given" do
    messages = surface({ "id" => "root", "component" => "Gauge", "@catalogId" => "elsewhere", "value" => 1 })

    expect(validator.validate(messages).sole.message).to include('Unknown catalog "elsewhere"')
  end

  it "still checks a message that carries no components" do
    message = { "version" => "1.0", "createSurface" => { "surfaceId" => 123, "components" => [], "junk" => 1 } }

    expect(validator.validate([ message ]).map(&:path)).to include("0.createSurface.surfaceId")
  end

  it "refuses a surface catalog it was not given, whatever its components name" do
    message = { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "catalogId" => "elsewhere",
      "components" => [ component("root", "Text", basic, text: "Hi") ] } }

    expect(validator.validate([ message ]).sole).to have_attributes(path: "0.createSurface.catalogId")
  end

  it "refuses a call into a catalog that is unknown or does not define the function" do
    call = ->(catalog_id) { { "@call" => "percent", "catalogId" => catalog_id, "args" => { "value" => 0.5 } } }

    expect(validator.validate(surface(component("root", "Text", basic, text: call.call("elsewhere")))).sole.message)
      .to include('Unknown catalog "elsewhere"')
    expect(validator.validate(surface(component("root", "Text", basic, text: call.call(basic.catalog_id)))).sole.message)
      .to include('does not define function "percent"')
  end

  it "finds by name the catalog of a component on a surface an earlier reply created" do
    update = ->(type, **properties) do
      [ { "version" => "1.0", "updateComponents" => { "surfaceId" => "s",
        "components" => [ { "id" => "x", "component" => type }.merge(properties.transform_keys(&:to_s)) ] } } ]
    end
    options = { allow_dangling_references: true, allow_missing_root: true }

    expect(validator.validate(update.call("Gauge", value: 1), **options)).to be_empty
    expect(validator.validate(update.call("Gauge", value: "high"), **options)).not_to be_empty
  end

  it "refuses two catalogs with one id" do
    expect { described_class.new([ basic, basic.with_pruning(components: %w[Text]) ]) }
      .to raise_error(A2ui::CatalogError, /share the id/)
  end

  it "reads a later update against the catalog its surface was created with" do
    create = { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "catalogId" => charts_catalog.catalog_id,
      "components" => [ { "id" => "root", "component" => "Gauge", "value" => 1 } ] } }
    update = { "version" => "1.0", "updateComponents" => { "surfaceId" => "s",
      "components" => [ { "id" => "root", "component" => "Gauge", "value" => 2 } ] } }

    expect(validator).to be_valid([ create, update ])
  end
end
