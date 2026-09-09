require "a2ui"

RSpec.describe A2ui::PayloadFixer do
  describe ".parse" do
    it "returns a parsed list unchanged" do
      expect(described_class.parse('[{"a": 1}]')).to eq([ { "a" => 1 } ])
    end

    it "wraps a single object in a list" do
      expect(described_class.parse('{"a": 1}')).to eq([ { "a" => 1 } ])
    end

    it "removes a trailing comma before a closing bracket" do
      expect(described_class.parse('[{"a": 1},]')).to eq([ { "a" => 1 } ])
    end

    it "removes a trailing comma before a closing brace" do
      expect(described_class.parse('{"a": 1,}')).to eq([ { "a" => 1 } ])
    end

    it "leaves commas inside string values alone" do
      expect(described_class.parse('[{"text": "one, two,"},]')).to eq([ { "text" => "one, two," } ])
    end

    it "replaces curly quotes with straight ones" do
      expect(described_class.parse("[{“a”: 1}]")).to eq([ { "a" => 1 } ])
    end

    it "raises when there is no trailing comma to blame" do
      expect { described_class.parse('[{"a": 1}') }
        .to raise_error(A2ui::ParseError, /Failed to parse A2UI JSON/)
    end

    it "keeps escaped quotes inside strings intact" do
      expect(described_class.parse('[{"text": "she said \\"hi,\\"",}]'))
        .to eq([ { "text" => 'she said "hi,"' } ])
    end

    it "raises for JSON no fix can save" do
      expect { described_class.parse("{oops}") }
        .to raise_error(A2ui::ParseError, /Failed to parse A2UI JSON/)
    end

    it "raises when the payload is neither an object nor a list" do
      expect { described_class.parse('"just a string"') }
        .to raise_error(A2ui::ParseError, /must be an object or an array/)
    end
  end
end
