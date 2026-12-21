require "a2ui"

RSpec.describe A2ui::Renderer::Expression do
  describe ".parse" do
    it "returns a plain string as a single literal" do
      expect(described_class.parse("Hello")).to eq([ "Hello" ])
    end

    it "splits literals from holes, in order" do
      expect(described_class.parse("Table for ${/booking/guests} people"))
        .to eq([ "Table for ", { "@path" => "/booking/guests" }, " people" ])
    end

    it "handles a template that is only a hole" do
      expect(described_class.parse("${/name}")).to eq([ { "@path" => "/name" } ])
    end

    it "handles several holes" do
      expect(described_class.parse("${/a}-${/b}"))
        .to eq([ { "@path" => "/a" }, "-", { "@path" => "/b" } ])
    end

    it "treats an escaped hole as literal text" do
      expect(described_class.parse("costs \\${5}")).to eq([ "costs ", "${", "5}" ])
    end

    it "drops empty segments" do
      expect(described_class.parse("${/a}${/b}"))
        .to eq([ { "@path" => "/a" }, { "@path" => "/b" } ])
    end

    it "raises on an unclosed hole" do
      expect { described_class.parse("Hello ${/name") }
        .to raise_error(A2ui::ExpressionError, /Unclosed interpolation/)
    end
  end

  describe ".parse_expression" do
    it "reads a path" do
      expect(described_class.parse_expression("/booking/guests")).to eq({ "@path" => "/booking/guests" })
    end

    it "reads a relative path" do
      expect(described_class.parse_expression("./name")).to eq({ "@path" => "./name" })
    end

    it "reads string literals with escapes" do
      expect(described_class.parse_expression(%q('a\nb'))).to eq("a\nb")
      expect(described_class.parse_expression('"quoted"')).to eq("quoted")
    end

    it "reads number literals" do
      expect(described_class.parse_expression("42")).to eq(42)
      expect(described_class.parse_expression("3.5")).to eq(3.5)
    end

    it "reads boolean literals and treats null as empty text" do
      expect(described_class.parse_expression("true")).to be(true)
      expect(described_class.parse_expression("false")).to be(false)
      expect(described_class.parse_expression("null")).to eq("")
    end

    it "does not mistake a longer word for a keyword" do
      expect(described_class.parse_expression("trueish")).to eq({ "@path" => "trueish" })
    end

    it "reads a function call with named arguments" do
      expect(described_class.parse_expression("formatNumber(value: /total, decimals: 2)"))
        .to eq({ "@call" => "formatNumber", "args" => { "value" => { "@path" => "/total" }, "decimals" => 2 } })
    end

    it "reads a call with no arguments" do
      expect(described_class.parse_expression("now()")).to eq({ "@call" => "now", "args" => {} })
    end

    it "reads nested calls" do
      expect(described_class.parse_expression("not(value: required(value: /name))"))
        .to eq({
          "@call" => "not",
          "args" => { "value" => { "@call" => "required", "args" => { "value" => { "@path" => "/name" } } } }
        })
    end

    it "ignores braces and quotes inside string arguments" do
      expect(described_class.parse("${formatString(value: 'a } b')}"))
        .to eq([ { "@call" => "formatString", "args" => { "value" => "a } b" } } ])
    end

    it "raises when an argument has no name" do
      expect { described_class.parse_expression("formatNumber(/total)") }
        .to raise_error(A2ui::ExpressionError, /Expected ':' after argument/)
    end

    it "raises when a call is not closed" do
      expect { described_class.parse_expression("formatNumber(value: 1") }
        .to raise_error(A2ui::ExpressionError, /Expected '\)'/)
    end

    it "raises on trailing characters" do
      expect { described_class.parse_expression("/a /b") }
        .to raise_error(A2ui::ExpressionError, /Unexpected characters at end/)
    end

    it "returns empty text for an empty expression" do
      expect(described_class.parse_expression("   ")).to eq("")
    end
  end
end
