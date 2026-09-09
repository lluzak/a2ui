require "a2ui"

RSpec.describe A2ui::ComponentReferences do
  let(:version) { "0.9.1" }
  let(:catalog) { A2ui::CatalogConfig.bundled(version: version).build(version: version) }
  let(:fields_map) { described_class.extract_fields(catalog) }

  describe ".extract_fields" do
    it "finds the properties that name a single component" do
      expect(fields_map["Card"].single).to include("child")
      expect(fields_map["Modal"].single).to include("trigger", "content")
    end

    it "finds the properties that name several components" do
      expect(fields_map["Row"].list).to include("children")
      expect(fields_map["Column"].list).to include("children")
    end

    it "finds references nested inside list items" do
      expect(fields_map["Tabs"].list).to include("tabs")
      expect(fields_map["Tabs"].nested["tabs"]).to include("child")
    end

    it "does not treat a component's own id or type as a reference" do
      expect(fields_map["Text"]).to be_nil
      expect(fields_map.values.flat_map { |fields| fields.single.to_a }).not_to include("id", "component")
    end

    context "with the v1.0 specification" do
      let(:version) { "1.0" }

      it "follows the Child indirection v1.0 introduced" do
        expect(fields_map["Card"].single).to include("child")
        expect(fields_map["Tabs"].nested["tabs"]).to include("child")
      end
    end
  end

  describe ".each_reference" do
    it "yields each id in a static child list with the property it came from" do
      component = { "id" => "root", "component" => "Row", "children" => %w[a b] }

      expect(described_class.each_reference(component, fields_map).to_a)
        .to eq([ [ "a", "children" ], [ "b", "children" ] ])
    end

    it "yields the template component of a dynamic child list" do
      component = {
        "id" => "root",
        "component" => "List",
        "children" => { "path" => "/items", "componentId" => "item_template" }
      }

      expect(described_class.each_reference(component, fields_map).to_a)
        .to eq([ [ "item_template", "children.componentId" ] ])
    end

    it "yields references nested inside list items and ignores their siblings" do
      component = {
        "id" => "root",
        "component" => "Tabs",
        "tabs" => [
          { "title" => "First", "child" => "one" },
          { "title" => "Second", "child" => "two" }
        ]
      }

      expect(described_class.each_reference(component, fields_map).to_a)
        .to eq([ [ "one", "tabs[0].child" ], [ "two", "tabs[1].child" ] ])
    end

    it "ignores properties that are not references" do
      component = { "id" => "root", "component" => "Text", "text" => "not_an_id" }

      expect(described_class.each_reference(component, fields_map).to_a).to be_empty
    end

    it "ignores components of a type the catalog does not define" do
      component = { "id" => "root", "component" => "Carousel", "children" => %w[a] }

      expect(described_class.each_reference(component, fields_map).to_a).to be_empty
    end
  end
end
