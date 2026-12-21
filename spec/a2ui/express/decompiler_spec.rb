# frozen_string_literal: true

RSpec.describe A2ui::Express::Decompiler do
  let(:catalog) { A2ui.default_format.default_catalog }
  let(:decompiler) { described_class.new(catalog) }
  let(:compiler) { A2ui::Express::Compiler.new(catalog) }

  examples = Dir[File.join(A2ui::Specification::ROOT, "v1_0/catalogs/basic/examples/*.json")]

  it "has the basic catalog's examples to work through" do
    expect(examples.size).to be > 40
  end

  examples.each do |path|
    it "writes #{File.basename(path)} as Express that compiles back to the same surface" do
      written = decompiler.decompile(JSON.parse(File.read(path)).fetch("messages"))
      recompiled = compiler.compile(written)

      expect { catalog.validator.validate!(recompiled) }.not_to raise_error
      expect(decompiler.decompile(recompiled)).to eq(written)
    end
  end

  it "writes a check without the component's own binding or the default message" do
    written = decompiler.decompile(compiler.compile(%(root = TextField("Name", $/name, checks=[?required]))))

    expect(written).to eq(%(root = TextField("Name", $/name, ?required)))
  end

  it "writes integral doubles with a decimal point and tiny ones with an exponent" do
    data = { "version" => "1.0", "updateDataModel" => { "surfaceId" => "s", "path" => "/n", "value" => [ 1500.0, 1.0e-7, 2 ] } }

    expect(decompiler.decompile([ data ])).to eq(%(surface("s")\n$/n = [1500.0, 1e-7, 2]))
  end

  it "folds a value written before the components into the surface's initial data" do
    messages = [
      { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "catalogId" => catalog.catalog_id } },
      { "version" => "1.0", "updateDataModel" => { "surfaceId" => "s", "path" => "/form/time", "value" => "18:00" } },
      { "version" => "1.0", "updateComponents" => { "surfaceId" => "s", "components" => [
        { "id" => "root", "component" => "Text", "text" => { "@path" => "/form/time" } }
      ] } }
    ]

    expect(decompiler.decompile(messages)).to eq(%(surface("s")\n$/form/time = "18:00"\nroot = Text($/form/time)))
  end

  it "writes a catalogId only where the name alone would not find the catalog" do
    both = [ catalog, charts_catalog ]
    messages = A2ui::Express::Compiler.new(both).compile(%(root = Column([Text(percent(0.5)), Gauge(0.5)])))
    written = described_class.new(both).decompile(messages)

    expect(written).not_to include("catalogId")
    expect(A2ui::Express::Compiler.new(both).compile(written)).to eq(messages)
  end

  it "writes v0.9.1 messages, ids that are not identifiers included" do
    old = A2ui.format(version: "0.9.1").default_catalog
    messages = [ { "version" => "v0.9.1", "updateComponents" => { "surfaceId" => "s", "components" => [
      { "id" => "title-1", "component" => "Text", "text" => { "path" => "/title" } }
    ] } } ]
    written = described_class.new(old).decompile(messages)

    expect(written).to eq(%(surface("s")\ntitle_1 = Text($/title, id="title-1")))
    expect(A2ui::Express::Compiler.new(old).compile(written)).to eq(messages)
  end
end
