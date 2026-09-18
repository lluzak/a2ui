require "a2ui"

RSpec.describe A2ui::Renderer::Coercion do
  describe ".to_text" do
    it "renders primitives as a person would read them" do
      expect(described_class.to_text("hi")).to eq("hi")
      expect(described_class.to_text(2)).to eq("2")
      expect(described_class.to_text(2.5)).to eq("2.5")
      expect(described_class.to_text(true)).to eq("true")
    end

    it "renders a missing value as empty rather than as the word null" do
      expect(described_class.to_text(nil)).to eq("")
    end

    it "renders structures as JSON" do
      expect(described_class.to_text({ "a" => 1 })).to eq('{"a":1}')
      expect(described_class.to_text([ 1, 2 ])).to eq("[1,2]")
    end

    it "falls back to the object's own rendering" do
      expect(described_class.to_text(:symbol)).to eq("symbol")
    end
  end

  describe ".to_boolean" do
    it "follows the protocol rather than Ruby, so empty things are false" do
      expect(described_class.to_boolean("")).to be(false)
      expect(described_class.to_boolean(0)).to be(false)
      expect(described_class.to_boolean([])).to be(false)
      expect(described_class.to_boolean({})).to be(false)
      expect(described_class.to_boolean(nil)).to be(false)
      expect(described_class.to_boolean(false)).to be(false)
    end

    it "is true for anything with something in it" do
      expect(described_class.to_boolean("x")).to be(true)
      expect(described_class.to_boolean(1)).to be(true)
      expect(described_class.to_boolean([ 1 ])).to be(true)
      expect(described_class.to_boolean({ "a" => 1 })).to be(true)
      expect(described_class.to_boolean(true)).to be(true)
      expect(described_class.to_boolean(:other)).to be(true)
    end
  end

  describe ".to_number" do
    it "reads numbers out of the strings bound data often holds" do
      expect(described_class.to_number("42")).to eq(42)
      expect(described_class.to_number(" 3.5 ")).to eq(3.5)
      expect(described_class.to_number(7)).to eq(7)
    end

    it "maps booleans the way arithmetic on them would" do
      expect(described_class.to_number(true)).to eq(1)
      expect(described_class.to_number(false)).to eq(0)
    end

    it "returns nil for anything that is not a number" do
      expect(described_class.to_number("abc")).to be_nil
      expect(described_class.to_number("")).to be_nil
      expect(described_class.to_number(nil)).to be_nil
      expect(described_class.to_number([ 1 ])).to be_nil
    end
  end
end
