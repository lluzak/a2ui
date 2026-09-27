require "a2ui"

RSpec.describe A2ui::Renderer::Component do
  describe ".from_payload" do
    it "splits the envelope from the component's own properties" do
      component = described_class.from_payload({ "id" => "root", "component" => "Text", "text" => "Hi" })

      expect(component.id).to eq("root")
      expect(component.type).to eq("Text")
      expect(component.properties).to eq({ "text" => "Hi" })
    end
  end

  describe "#to_payload" do
    it "puts it back the way it arrived" do
      payload = { "id" => "root", "component" => "Text", "text" => "Hi" }

      expect(described_class.from_payload(payload).to_payload).to eq(payload)
    end
  end

  describe "equality" do
    it "compares on what the component is, not on identity" do
      one = described_class.new(id: "a", type: "Text", properties: { "text" => "x" })
      same = described_class.new(id: "a", type: "Text", properties: { "text" => "x" })
      different = described_class.new(id: "a", type: "Text", properties: { "text" => "y" })

      expect(one).to eq(same)
      expect(one).not_to eq(different)
      expect([ one, same ].uniq.size).to eq(1)
    end
  end
end
