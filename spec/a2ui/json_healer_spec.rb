require "a2ui"

RSpec.describe A2ui::JsonHealer do
  def heal(fragment, cuttable_keys: A2ui::Constants::DEFAULT_CUTTABLE_KEYS)
    described_class.heal(fragment, cuttable_keys: cuttable_keys)
  end

  describe ".heal" do
    it "closes open objects and arrays" do
      expect(heal('{"a": {"b": [1, 2')).to eq('{"a": {"b": [1, 2]}}')
    end

    it "drops a dangling comma before closing" do
      expect(heal('{"a": 1,')).to eq('{"a": 1}')
    end

    it "returns nil for an empty fragment" do
      expect(heal("   ")).to be_nil
    end

    it "leaves complete JSON alone" do
      expect(heal('{"a": 1}')).to eq('{"a": 1}')
    end

    it "closes a truncated value when its key is cuttable" do
      expect(heal('{"id": "t", "component": "Text", "text": "Half a sen'))
        .to eq('{"id": "t", "component": "Text", "text": "Half a sen"}')
    end

    it "refuses to close a truncated value when its key is not cuttable" do
      expect(heal('{"id": "compone')).to be_nil
    end

    it "refuses to close a key that is still being written" do
      expect(heal('{"id": "t", "compo')).to be_nil
    end

    it "honours a catalog's own cuttable keys" do
      expect(heal('{"headline": "Break', cuttable_keys: %w[headline]))
        .to eq('{"headline": "Break"}')
      expect(heal('{"text": "Break', cuttable_keys: %w[headline])).to be_nil
    end

    it "refuses to cut a value that is turning into a URL" do
      expect(heal('{"valueString": "https://example.com/imag')).to be_nil
    end

    it "refuses to cut a value bound to a URL-like data key" do
      expect(heal('{"key": "imageUrl", "valueString": "example.com/pho')).to be_nil
    end

    it "cuts an ordinary valueString" do
      expect(heal('{"key": "headline", "valueString": "Some te'))
        .to eq('{"key": "headline", "valueString": "Some te"}')
    end

    it "drops a property whose value had not started yet" do
      healed = described_class.heal('{"a": 1, "text":')

      expect(healed).to eq('{"a": 1}')
      expect { JSON.parse(healed) }.not_to raise_error
    end

    it "drops the only property when nothing follows its key" do
      expect(described_class.heal('{"text":')).to eq("{}")
    end

    it "always returns something parseable when it returns at all" do
      fragment = '[{"updateComponents":{"components":[{"id":"t","component":"Text","text":'

      expect { JSON.parse(described_class.heal(fragment)) }.not_to raise_error
    end

    it "ignores brackets that appear inside strings" do
      expect(heal('{"text": "a { b [ c"')).to eq('{"text": "a { b [ c"}')
    end

    it "ignores an escaped quote when deciding whether a string is open" do
      expect(heal('{"text": "she said \\"hi\\""')).to eq('{"text": "she said \\"hi\\""}')
    end
  end
end
