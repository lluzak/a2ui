require "a2ui"

RSpec.describe A2ui::Renderer::DataModel do
  subject(:model) { described_class.new(data) }

  let(:data) { { "booking" => { "guests" => 2, "rows" => [ { "name" => "Ada" } ] } } }

  describe "#get" do
    it "reads a nested value by JSON pointer" do
      expect(model.get("/booking/guests")).to eq(2)
    end

    it "reads through an array index" do
      expect(model.get("/booking/rows/0/name")).to eq("Ada")
    end

    it "returns the whole model for the root pointer" do
      expect(model.get("/")).to eq(data)
      expect(model.get("")).to eq(data)
    end

    it "returns nil for a path that is not there" do
      expect(model.get("/booking/table")).to be_nil
      expect(model.get("/nothing/at/all")).to be_nil
    end

    it "returns nil for an out-of-range or non-numeric array index" do
      expect(model.get("/booking/rows/9")).to be_nil
      expect(model.get("/booking/rows/name")).to be_nil
    end

    it "returns nil when the path runs through a primitive" do
      expect(model.get("/booking/guests/deeper")).to be_nil
    end

    it "unescapes ~1 as a slash and ~0 as a tilde" do
      model.set("/odd~1key", "slash")
      model.set("/odd~0key", "tilde")

      expect(model.data).to include("odd/key" => "slash", "odd~key" => "tilde")
    end

    it "refuses path segments the reference renderer forbids" do
      expect { model.get("/__proto__/x") }
        .to raise_error(A2ui::DataError, /Forbidden path segment/)
    end
  end

  describe "#set" do
    it "writes a nested value" do
      model.set("/booking/guests", 4)

      expect(model.get("/booking/guests")).to eq(4)
    end

    it "replaces the whole model at the root" do
      model.set("/", { "fresh" => true })

      expect(model.data).to eq({ "fresh" => true })
    end

    it "creates the objects on the way to a path" do
      model.set("/a/b/c", "deep")

      expect(model.data["a"]["b"]["c"]).to eq("deep")
    end

    it "creates an array when the next segment is a number" do
      model.set("/rows/0/name", "Grace")

      expect(model.data["rows"]).to be_an(Array)
      expect(model.data["rows"][0]).to eq({ "name" => "Grace" })
    end

    it "stores nil as a value rather than treating it as a removal" do
      model.set("/booking/guests", nil)

      expect(model.key?("/booking/guests")).to be(true)
      expect(model.get("/booking/guests")).to be_nil
    end

    it "refuses to write through a primitive" do
      expect { model.set("/booking/guests/nested", 1) }
        .to raise_error(A2ui::DataError, /is a primitive value/)
    end

    it "refuses a non-numeric index into an array" do
      expect { model.set("/booking/rows/first", 1) }
        .to raise_error(A2ui::DataError, /non-numeric segment/)
    end

    it "appends to an array by index" do
      model.set("/booking/rows/1", { "name" => "Grace" })

      expect(model.get("/booking/rows/1/name")).to eq("Grace")
    end
  end

  describe "#delete" do
    it "removes a key from an object" do
      model.delete("/booking/guests")

      expect(model.key?("/booking/guests")).to be(false)
    end

    it "removes an element from an array" do
      model.set("/booking/rows/1", { "name" => "Grace" })
      model.delete("/booking/rows/0")

      expect(model.get("/booking/rows")).to eq([ { "name" => "Grace" } ])
    end

    it "empties the model at the root" do
      model.delete("/")

      expect(model.data).to eq({})
    end

    it "leaves a path that was never there alone" do
      expect { model.delete("/nothing") }.not_to raise_error
    end
  end

  describe "#key?" do
    it "tells a stored nil apart from a missing key" do
      model.set("/booking/table", nil)

      expect(model.key?("/booking/table")).to be(true)
      expect(model.key?("/booking/seat")).to be(false)
    end
  end
end
