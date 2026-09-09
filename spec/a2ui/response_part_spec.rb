require "a2ui"

RSpec.describe A2ui::ResponsePart do
  describe "#text? and #a2ui?" do
    it "tells prose apart from UI" do
      prose = described_class.new(text: "hello")
      surface = described_class.new(messages: [ { "version" => "v0.9.1" } ])

      expect(prose).to be_text
      expect(prose).not_to be_a2ui
      expect(surface).to be_a2ui
      expect(surface).not_to be_text
    end

    it "counts a raw block as UI even before it is compiled" do
      expect(described_class.new(raw: "[]")).to be_a2ui
    end
  end

  describe "#final?" do
    it "defaults to true and is false for a part cut off mid-stream" do
      expect(described_class.new(text: "hi")).to be_final
      expect(described_class.new(raw: "[{", final: false)).not_to be_final
    end
  end

  describe "equality" do
    it "compares on content rather than identity" do
      one = described_class.new(text: "hi", messages: [ { "a" => 1 } ])
      same = described_class.new(text: "hi", messages: [ { "a" => 1 } ])
      different = described_class.new(text: "hi", messages: [ { "a" => 2 } ])

      expect(one).to eq(same)
      expect(one).not_to eq(different)
      expect(one).not_to eq("hi")
    end

    it "hashes equal parts alike, so they deduplicate" do
      one = described_class.new(text: "hi")
      same = described_class.new(text: "hi")

      expect([ one, same ].uniq.size).to eq(1)
    end
  end

  describe "#inspect" do
    it "shows what the part carries" do
      expect(described_class.new(text: "hi").inspect).to include('text="hi"', "final=true")
    end
  end
end
