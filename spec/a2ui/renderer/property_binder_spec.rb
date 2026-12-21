require "a2ui"

RSpec.describe A2ui::Renderer::PropertyBinder do
  subject(:binder) { described_class.new(catalog: catalog, functions: functions) }

  let(:version) { "0.9.1" }
  let(:catalog) { A2ui::CatalogConfig.bundled(version: version).build(version: version) }
  let(:functions) { A2ui::Renderer::Functions.new }

  let(:model) do
    A2ui::Renderer::DataModel.new(
      "booking" => { "name" => "Ada", "guests" => 2 },
      "restaurants" => [ { "title" => "Golden Fork" }, { "title" => "Pizzeria Roma" } ]
    )
  end

  let(:context) do
    A2ui::Renderer::DataContext.new(data_model: model, functions: functions,
      specification: A2ui::Specification.for(version))
  end

  def component(payload)
    A2ui::Renderer::Component.from_payload(payload)
  end

  describe "#behaviors_for" do
    it "classifies each property from the catalog schema" do
      behaviors = binder.behaviors_for("Button")

      expect(behaviors["child"].kind).to eq(:child)
      expect(behaviors["action"].kind).to eq(:action)
    end

    it "recognises a list of children" do
      expect(binder.behaviors_for("Row")["children"].kind).to eq(:child_list)
    end

    it "recognises bindable text" do
      expect(binder.behaviors_for("Text")["text"].kind).to eq(:dynamic)
    end

    it "returns nothing for a component the catalog does not define" do
      expect(binder.behaviors_for("Carousel")).to eq({})
    end
  end

  describe "#bind" do
    it "resolves a bound value against the data" do
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => { "path" => "/booking/name" }),
        context)

      expect(bound["text"]).to eq("Ada")
    end

    it "leaves a literal alone" do
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => "Hello"), context)

      expect(bound["text"]).to eq("Hello")
    end

    it "resolves a function call in a bound value" do
      value = { "call" => "formatString", "args" => { "value" => "Hi ${/booking/name}" } }
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => value), context)

      expect(bound["text"]).to eq("Hi Ada")
    end

    it "turns a fixed child list into children in the current scope" do
      bound = binder.bind(component("id" => "r", "component" => "Row", "children" => %w[a b]), context)

      expect(bound["children"].map(&:id)).to eq(%w[a b])
      expect(bound["children"].map(&:path)).to eq(%w[/ /])
    end

    it "draws a template once per item, each in its own scope" do
      template = { "path" => "/restaurants", "componentId" => "card" }
      bound = binder.bind(component("id" => "r", "component" => "Column", "children" => template), context)

      expect(bound["children"].map(&:id)).to eq(%w[card card])
      expect(bound["children"].map(&:path)).to eq(%w[/restaurants/0 /restaurants/1])
    end

    it "draws nothing for a template over data that is not there yet" do
      template = { "path" => "/missing", "componentId" => "card" }
      bound = binder.bind(component("id" => "r", "component" => "Column", "children" => template), context)

      expect(bound["children"]).to eq([])
    end

    it "keeps a single child as the id it is" do
      bound = binder.bind(component("id" => "c", "component" => "Card", "child" => "inner"), context)

      expect(bound["child"]).to eq("inner")
    end

    it "resolves the bindings inside an action" do
      action = { "event" => { "name" => "book", "context" => { "guests" => { "path" => "/booking/guests" } } } }
      bound = binder.bind(
        component("id" => "b", "component" => "Button", "child" => "label", "action" => action), context
      )

      expect(bound["action"]).to eq({ "event" => { "name" => "book", "context" => { "guests" => 2 } } })
    end

    it "resolves references nested inside a list of objects" do
      tabs = [ { "title" => { "path" => "/booking/name" }, "child" => "one" } ]
      bound = binder.bind(component("id" => "t", "component" => "Tabs", "tabs" => tabs), context)

      expect(bound["tabs"].first["title"]).to eq("Ada")
      expect(bound["tabs"].first["child"]).to eq("one")
    end

    it "resolves each item in a scoped context, so one definition draws a list" do
      scoped = context.nested("/restaurants/1")
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => { "path" => "title" }), scoped)

      expect(bound["text"]).to eq("Pizzeria Roma")
    end

    it "passes through properties the catalog does not describe" do
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => "x", "variant" => "h1"), context)

      expect(bound["variant"]).to eq("h1")
    end
  end

  describe "validation rules" do
    def rules
      [
        { "condition" => { "call" => "required", "args" => { "value" => { "path" => "/booking/note" } } },
          "message" => "A note is required" },
        { "condition" => { "call" => "required", "args" => { "value" => { "path" => "/booking/name" } } },
          "message" => "A name is required" }
      ]
    end

    it "evaluates the rules into a verdict the component can draw" do
      bound = binder.bind(
        component("id" => "f", "component" => "TextField", "label" => "Note", "checks" => rules), context
      )

      expect(bound["isValid"]).to be(false)
      expect(bound["validationErrors"]).to eq([ "A note is required" ])
    end

    it "reports valid when every rule passes" do
      model.set("/booking/note", "window seat")
      bound = binder.bind(
        component("id" => "f", "component" => "TextField", "label" => "Note", "checks" => rules), context
      )

      expect(bound["isValid"]).to be(true)
      expect(bound["validationErrors"]).to be_empty
    end

    it "reports invalid when a failing rule has no message" do
      silent = [ { "condition" => { "call" => "required", "args" => { "value" => { "path" => "/booking/note" } } } } ]
      bound = binder.bind(
        component("id" => "f", "component" => "TextField", "label" => "Note", "checks" => silent), context
      )

      expect(bound["isValid"]).to be(false)
      expect(bound["validationErrors"]).to be_empty
    end

    it "keeps the rules themselves, so a component can still inspect them" do
      bound = binder.bind(
        component("id" => "f", "component" => "TextField", "label" => "Note", "checks" => rules), context
      )

      expect(bound["checks"]).to eq(rules)
    end
  end

  context "with the v1.0 specification" do
    let(:version) { "1.0" }

    it "follows the Child indirection v1.0 introduced" do
      expect(binder.behaviors_for("Card")["child"].kind).to eq(:child)
    end

    it "binds the same way" do
      bound = binder.bind(component("id" => "t", "component" => "Text", "text" => { "@path" => "/booking/name" }),
        context)

      expect(bound["text"]).to eq("Ada")
    end
  end
end
