require "a2ui"

RSpec.describe A2ui::Renderer::Surface do
  subject(:surface) { described_class.new(id: "s1", catalog: catalog) }

  let(:catalog) { A2ui.default_format.default_catalog }

  describe "#apply_component" do
    it "adds a component" do
      surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Hi" })

      expect(surface.root.type).to eq("Text")
      expect(surface.root.properties).to eq({ "text" => "Hi" })
    end

    it "updates one already there without changing its identity" do
      first = surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Hi" })
      again = surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Bye" })

      expect(again).to equal(first)
      expect(again.properties).to eq({ "text" => "Bye" })
    end

    it "keeps the known type when a later message omits it" do
      surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Hi" })
      surface.apply_component({ "id" => "root", "text" => "Bye" })

      expect(surface.root.type).to eq("Text")
    end

    it "rejects a component with no id" do
      expect { surface.apply_component({ "component" => "Text" }) }
        .to raise_error(A2ui::ValidationError, /missing an id/)
    end

    it "rejects a new component with no type" do
      expect { surface.apply_component({ "id" => "root" }) }
        .to raise_error(A2ui::ValidationError, /without a component type/)
    end
  end

  describe "#catalog_for" do
    subject(:surface) { described_class.new(id: "s1", catalog: catalog, catalogs: [ catalog, charts_catalog ]) }

    it "is the surface's catalog for a component that names none" do
      expect(surface.catalog_for(surface.apply_component({ "id" => "root", "component" => "Text" }))).to equal(catalog)
    end

    it "is the catalog a component names, or nil when the surface does not hold it" do
      gauge = { "id" => "gauge", "component" => "Gauge", "@catalogId" => charts_catalog.catalog_id }
      stray = { "id" => "stray", "component" => "Gauge", "@catalogId" => "elsewhere" }

      expect(surface.catalog_for(surface.apply_component(gauge)).catalog_id).to eq(charts_catalog.catalog_id)
      expect(surface.catalog_for(surface.apply_component(stray))).to be_nil
    end
  end

  describe "#remove_component" do
    it "takes a component off the surface" do
      surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Hi" })

      expect(surface.remove_component("root").id).to eq("root")
      expect(surface.component("root")).to be_nil
    end
  end

  describe "#renderable?" do
    it "is false until the root arrives" do
      expect(surface).not_to be_renderable

      surface.apply_component({ "id" => "root", "component" => "Text", "text" => "Hi" })

      expect(surface).to be_renderable
    end
  end

  describe "#send_data_model?" do
    it "reports what createSurface asked for" do
      expect(surface).not_to be_send_data_model
      expect(described_class.new(id: "s2", catalog: catalog, send_data_model: true)).to be_send_data_model
    end
  end

  describe "#apply_fields" do
    it "writes submitted values into the data model by their pointers" do
      surface.apply_fields({ "/booking/name" => "Ada" })

      expect(surface.data_model.get("/booking/name")).to eq("Ada")
    end

    it "ignores anything that is not a pointer, so stray parameters cannot write" do
      surface.apply_fields({ "authenticity_token" => "x", "" => "y" })

      expect(surface.data).to eq({})
    end

    it "does nothing when there is nothing to apply" do
      expect { surface.apply_fields(nil) }.not_to raise_error
    end
  end

  describe "#action_event" do
    before do
      surface.data_model.set("/guests", 2)
      surface.apply_component({
        "id" => "confirm", "component" => "Button", "child" => "label",
        "action" => { "event" => { "name" => "confirm", "context" => { "guests" => { "@path" => "/guests" } } } }
      })
    end

    it "builds a renderer-to-agent event with the context resolved" do
      event = surface.action_event(component_id: "confirm", action_name: "confirm")

      expect(event["version"]).to eq("1.0")
      expect(event["action"]).to include(
        "name" => "confirm", "surfaceId" => "s1", "sourceComponentId" => "confirm", "context" => { "guests" => 2 }
      )
      expect(event["action"]["timestamp"]).to match(/\A\d{4}-\d{2}-\d{2}T/)
    end

    it "reflects values applied since the surface was drawn" do
      surface.apply_fields({ "/guests" => 4 })

      expect(surface.action_event(component_id: "confirm", action_name: "confirm").dig("action", "context"))
        .to eq({ "guests" => 4 })
    end

    it "refuses a name the component does not declare" do
      expect { surface.action_event(component_id: "confirm", action_name: "cancel") }
        .to raise_error(A2ui::ValidationError, /declares action "confirm", not "cancel"/)
    end

    it "refuses a component that is not on the surface" do
      expect { surface.action_event(component_id: "ghost", action_name: "confirm") }
        .to raise_error(A2ui::StateError, /No component "ghost"/)
    end

    it "refuses a component that declares no action" do
      surface.apply_component({ "id" => "label", "component" => "Text", "text" => "Confirm" })

      expect { surface.action_event(component_id: "label", action_name: "confirm") }
        .to raise_error(A2ui::StateError, /declares no action/)
    end
  end
end
