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
end
