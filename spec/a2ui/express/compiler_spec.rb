# frozen_string_literal: true

RSpec.describe A2ui::Express::Compiler do
  let(:catalog) { A2ui.default_format.default_catalog }

  def compile(source)
    described_class.new(catalog).compile(source)
  end

  it "compiles a form against the basic catalog into a valid createSurface" do
    messages = compile(<<~EXPRESS)
      root = Card(Column([name, time, book]))
      name = TextField("Name", $/name, checks=[?required])
      time = ChoicePicker("Time", _, ["18:00", "19:00"], $/time)
      book = Button(Text("Book"), action=Event("book", {time: $/time}))
      $/time = ["18:00"]
    EXPRESS

    create = messages.sole.fetch("createSurface")
    components = create["components"].to_h { |c| [ c["id"], c ] }
    expect(components.keys).to eq(%w[root root_child name time book book_child])
    expect(components["time"]["options"]).to eq([ { "label" => "18:00", "value" => "18:00" },
      { "label" => "19:00", "value" => "19:00" } ])
    expect(components["name"]["@checks"].sole["condition"]).to eq("@call" => "required",
      "args" => { "value" => { "@path" => "/name" } })
    expect(components["book"]["action"]).to eq("event" => { "name" => "book", "context" => { "time" => { "@path" => "/time" } } })
    expect(create["dataModel"]).to eq("time" => [ "18:00" ])
    expect { catalog.validator.validate!(messages) }.not_to raise_error
  end

  it "updates rather than creates a surface when the block has no root" do
    expect(compile(%(surface("s1")\ntitle = Text("Hi")\n$/n = 1)).map(&:keys).map(&:last)).to eq(%w[updateComponents updateDataModel])
  end

  it "rejects what the catalog does not declare" do
    expect { compile(%(root = Text("Hi", size=2))) }.to raise_error(A2ui::ValidationError, /'size' is not a valid property/)
    expect { compile(%(root = Gauge(1))) }.to raise_error(A2ui::ValidationError, /Unknown component 'Gauge'/)
  end

  it "needs a root or a data assignment" do
    expect { compile("") }.to raise_error(A2ui::ParseError, /Root target/)
  end

  context "with several catalogs" do
    subject(:compiler) { described_class.new([ catalog, charts_catalog ]) }

    it "names each component's catalog and leaves the surface without one" do
      create = compiler.compile(%(root = Column([Text("Load"), Gauge(0.5)]))).sole.fetch("createSurface")

      expect(create).not_to include("catalogId")
      expect(create["components"].map { |c| c["@catalogId"] })
        .to eq([ catalog.catalog_id, catalog.catalog_id, charts_catalog.catalog_id ])
    end

    it "names the catalog of a function call" do
      text = compiler.compile(%(root = Text(percent(0.5)))).sole.dig("createSurface", "components", 0, "text")

      expect(text).to include("@call" => "percent", "catalogId" => charts_catalog.catalog_id)
    end

    it "refuses a catalog on the surface line" do
      expect { compiler.compile(%(surface("s", "#{catalog.catalog_id}")\nroot = Text("Hi"))) }
        .to raise_error(A2ui::ValidationError, /a surface names no catalog/)
    end

    it "asks which catalog is meant when two define a name" do
      twin = A2ui::CatalogConfig.from_schema(name: "twin", schema: charts_catalog.catalog_schema.merge("catalogId" => "twin"))
        .build(version: "1.0")
      twins = described_class.new([ charts_catalog, twin ])

      expect { twins.compile("root = Gauge(1)") }.to raise_error(A2ui::ValidationError, /defined in several catalogs/)
      expect(twins.compile(%(root = Gauge(1, catalogId="twin"))).sole.dig("createSurface", "components", 0))
        .to include("@catalogId" => "twin")
    end

    it "refuses catalogs of different versions" do
      expect { described_class.new([ catalog, A2ui.format(version: "0.9.1").default_catalog ]) }
        .to raise_error(A2ui::CatalogError, /different A2UI versions/)
    end
  end

  context "with a v0.9.1 catalog" do
    subject(:compiler) { described_class.new(old) }

    let(:old) { A2ui.format(version: "0.9.1").default_catalog }

    it "sends components and data after a bare createSurface, with unprefixed keys" do
      messages = compiler.compile(%(root = TextField("Name", $/name, checks=[?required])\n$/name = "Ann"))

      expect(messages.map { |m| (m.keys - [ "version" ]).sole }).to eq(%w[createSurface updateComponents updateDataModel])
      expect(messages.map { |m| m["version"] }.uniq).to eq([ "v0.9.1" ])
      field = messages[1].dig("updateComponents", "components", 0)
      expect(field["value"]).to eq("path" => "/name")
      expect(field["checks"].sole["condition"]).to include("call" => "required")
      expect { old.validator.validate!(messages) }.not_to raise_error
    end

    it "refuses what only v1.0 has" do
      expect { compiler.compile(%(root = Text(@index()))) }.to raise_error(A2ui::ValidationError, /Unknown system function/)
      expect { compiler.compile(%(root = Button(Text("Go"), action=Event("go", userMessage="Going")))) }
        .to raise_error(A2ui::ValidationError, /userMessage requires protocol v1.0/)
      expect { compiler.compile(%(root = Text("Hi")\nopenUrl("https://example.com"))) }
        .to raise_error(A2ui::ValidationError, /Standalone function calls are not supported/)
    end
  end
end
