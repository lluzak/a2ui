require "a2ui"

RSpec.describe A2ui::Renderer::Functions do
  subject(:functions) { described_class.new }

  let(:model) do
    A2ui::Renderer::DataModel.new("booking" => { "guests" => 2, "name" => "Ada" })
  end

  let(:context) do
    A2ui::Renderer::DataContext.new(data_model: model, functions: functions)
  end

  def call(name, args = {})
    functions.call(name, args, context)
  end

  describe "#call" do
    it "raises for a function the catalog does not provide" do
      expect { call("teleport") }
        .to raise_error(A2ui::ExpressionError, /Unknown function "teleport".*formatString/m)
    end

    it "wraps an unexpected failure as an expression error" do
      functions.register("boom") { |_args, _context| raise "kaboom" }

      expect { call("boom") }.to raise_error(A2ui::ExpressionError, /Function "boom" failed: kaboom/)
    end
  end

  describe "arithmetic" do
    it "adds, subtracts, multiplies and divides" do
      expect(call("add", { "a" => 2, "b" => 3 })).to eq(5)
      expect(call("subtract", { "a" => 5, "b" => 3 })).to eq(2)
      expect(call("multiply", { "a" => 4, "b" => 3 })).to eq(12)
      expect(call("divide", { "a" => 9, "b" => 2 })).to eq(4.5)
    end

    it "coerces numeric strings, since bound data is not always typed" do
      expect(call("add", { "a" => "2", "b" => 3 })).to eq(5)
    end

    it "returns infinity for a division by zero rather than raising" do
      expect(call("divide", { "a" => 1, "b" => 0 })).to eq(Float::INFINITY)
    end

    it "returns NaN when a value is not a number at all" do
      expect(call("divide", { "a" => "abc", "b" => 2 })).to be_nan
    end
  end

  describe "comparison" do
    it "compares numbers" do
      expect(call("greaterThan", { "a" => 3, "b" => 2 })).to be(true)
      expect(call("lessThan", { "a" => 3, "b" => 2 })).to be(false)
    end

    it "compares strings" do
      expect(call("lessThan", { "a" => "apple", "b" => "banana" })).to be(true)
    end

    it "answers false rather than raising when the values cannot be compared" do
      expect(call("greaterThan", { "a" => { "x" => 1 }, "b" => 2 })).to be(false)
    end

    it "checks equality" do
      expect(call("equals", { "a" => "x", "b" => "x" })).to be(true)
      expect(call("notEquals", { "a" => "x", "b" => "y" })).to be(true)
    end
  end

  describe "logic" do
    it "applies the protocol's truthiness, not Ruby's" do
      expect(call("and", { "values" => [ 1, "yes" ] })).to be(true)
      expect(call("and", { "values" => [ 1, "" ] })).to be(false)
      expect(call("or", { "values" => [ 0, "" ] })).to be(false)
      expect(call("or", { "values" => [ 0, "x" ] })).to be(true)
      expect(call("not", { "value" => 0 })).to be(true)
    end
  end

  describe "strings" do
    it "checks containment and affixes" do
      expect(call("contains", { "string" => "hello", "substring" => "ell" })).to be(true)
      expect(call("startsWith", { "string" => "hello", "prefix" => "he" })).to be(true)
      expect(call("endsWith", { "string" => "hello", "suffix" => "lo" })).to be(true)
    end
  end

  describe "validation" do
    it "treats nil, empty strings and empty lists as missing" do
      expect(call("required", { "value" => "x" })).to be(true)
      expect(call("required", { "value" => "" })).to be(false)
      expect(call("required", { "value" => nil })).to be(false)
      expect(call("required", { "value" => [] })).to be(false)
      expect(call("required", { "value" => false })).to be(true)
    end

    it "matches a regular expression" do
      expect(call("regex", { "value" => "AB12", "pattern" => "^[A-Z]{2}\\d{2}$" })).to be(true)
      expect(call("regex", { "value" => "nope", "pattern" => "^[A-Z]{2}\\d{2}$" })).to be(false)
    end

    it "reports an unusable pattern" do
      expect { call("regex", { "value" => "x", "pattern" => "[" }) }
        .to raise_error(A2ui::ExpressionError, /Invalid regex pattern/)
    end

    it "bounds length and numbers" do
      expect(call("length", { "value" => "abc", "min" => 2, "max" => 4 })).to be(true)
      expect(call("length", { "value" => "a", "min" => 2 })).to be(false)
      expect(call("numeric", { "value" => 5, "min" => 1, "max" => 10 })).to be(true)
      expect(call("numeric", { "value" => "abc" })).to be(false)
    end

    it "checks an email address" do
      expect(call("email", { "value" => "ada@example.com" })).to be(true)
      expect(call("email", { "value" => "ada@" })).to be(false)
    end
  end

  describe "formatString" do
    it "resolves the holes against the calling context" do
      expect(call("formatString", { "value" => "Table for ${/booking/guests}" }))
        .to eq("Table for 2")
    end

    it "leaves a template with no holes alone" do
      expect(call("formatString", { "value" => "Just text" })).to eq("Just text")
    end

    it "renders a missing binding as empty rather than as null" do
      expect(call("formatString", { "value" => "Hi ${/booking/nickname}!" })).to eq("Hi !")
    end

    it "resolves a nested call inside a hole" do
      expect(call("formatString", { "value" => "${formatNumber(value: 1234.5, decimals: 1)}" }))
        .to eq("1,234.5")
    end
  end

  describe "formatNumber" do
    it "groups thousands by default" do
      expect(call("formatNumber", { "value" => 1234567 })).to eq("1,234,567")
    end

    it "honours a decimal count" do
      expect(call("formatNumber", { "value" => 1234.5678, "decimals" => 2 })).to eq("1,234.57")
    end

    it "can turn grouping off" do
      expect(call("formatNumber", { "value" => 1234567, "grouping" => false })).to eq("1234567")
    end

    it "keeps at most three decimals and drops trailing zeros when none are asked for" do
      expect(call("formatNumber", { "value" => 1234.5678 })).to eq("1,234.568")
      expect(call("formatNumber", { "value" => 1234.0 })).to eq("1,234")
    end

    it "separates digits the way the current locale does" do
      locales = I18n.available_locales
      I18n.available_locales = locales + [ :de ]
      I18n.backend.store_translations(:de, number: { format: { delimiter: ".", separator: "," } })

      I18n.with_locale(:de) do
        expect(call("formatNumber", { "value" => 1234.5, "decimals" => 2 })).to eq("1.234,50")
      end
    ensure
      I18n.available_locales = locales
    end

    it "returns empty for something that is not a number" do
      expect(call("formatNumber", { "value" => "abc" })).to eq("")
    end
  end

  describe "formatCurrency" do
    it "uses the symbol for a currency it knows" do
      expect(call("formatCurrency", { "value" => 1234.5, "currency" => "USD" })).to eq("$1,234.50")
      expect(call("formatCurrency", { "value" => 10, "currency" => "EUR" })).to eq("€10.00")
    end

    it "puts the symbol where the currency puts it" do
      expect(call("formatCurrency", { "value" => 10, "currency" => "SEK" })).to eq("10.00 kr")
      expect(call("formatCurrency", { "value" => 10, "currency" => "CHF" })).to eq("CHF 10.00")
    end

    it "takes the decimal count from the currency" do
      expect(call("formatCurrency", { "value" => 1000, "currency" => "JPY" })).to eq("\u00a51,000")
      expect(call("formatCurrency", { "value" => 1.5, "currency" => "BHD" })).to eq("\u062f.\u0628 1.500")
    end

    it "falls back to the code for one it does not know" do
      expect(call("formatCurrency", { "value" => 10, "currency" => "XYZ" })).to eq("XYZ 10.00")
    end

    it "keeps the sign outside the symbol" do
      expect(call("formatCurrency", { "value" => -5, "currency" => "USD" })).to eq("-$5.00")
    end
  end

  describe "formatDate" do
    it "formats with date-fns tokens" do
      expect(call("formatDate", { "value" => "2026-08-19T10:30:00Z", "format" => "yyyy-MM-dd" }))
        .to eq("2026-08-19")
      expect(call("formatDate", { "value" => "2026-08-19T10:30:00Z", "format" => "EEEE d MMMM yyyy" }))
        .to eq("Wednesday 19 August 2026")
    end

    it "reads the single-letter tokens the schema lists" do
      expect(call("formatDate", { "value" => "2026-08-04T09:05:00Z", "format" => "E M/d H:mm" }))
        .to eq("Tue 8/4 9:05")
      expect(call("formatDate", { "value" => "2026-08-04T14:30:00Z", "format" => "h:mm a" }))
        .to eq("2:30 PM")
    end

    it "names months and days in the current locale" do
      locales = I18n.available_locales
      I18n.available_locales = locales + [ :de ]
      I18n.backend.store_translations(:de, date: {
        month_names: [ nil, *%w[Januar Februar März April Mai Juni Juli August September Oktober November Dezember] ],
        day_names: %w[Sonntag Montag Dienstag Mittwoch Donnerstag Freitag Samstag]
      })

      I18n.with_locale(:de) do
        expect(call("formatDate", { "value" => "2026-03-18T10:30:00Z", "format" => "EEEE d. MMMM yyyy" }))
          .to eq("Mittwoch 18. März 2026")
      end
    ensure
      I18n.available_locales = locales
    end

    it "returns ISO on request" do
      expect(call("formatDate", { "value" => "2026-08-19T10:30:00Z", "format" => "ISO" }))
        .to eq("2026-08-19T10:30:00Z")
    end

    it "returns empty for a date it cannot read" do
      expect(call("formatDate", { "value" => "not a date", "format" => "yyyy" })).to eq("")
      expect(call("formatDate", { "value" => nil, "format" => "yyyy" })).to eq("")
    end
  end

  describe "pluralize" do
    it "picks the singular for one and the other form otherwise" do
      args = { "one" => "1 guest", "other" => "many guests" }

      expect(call("pluralize", args.merge("value" => 1))).to eq("1 guest")
      expect(call("pluralize", args.merge("value" => 3))).to eq("many guests")
      expect(call("pluralize", args.merge("value" => 0))).to eq("many guests")
    end

    it "prefers an explicit form for zero, one and two" do
      args = { "zero" => "nobody", "two" => "a pair", "other" => "many guests" }

      expect(call("pluralize", args.merge("value" => 0))).to eq("nobody")
      expect(call("pluralize", args.merge("value" => 2.0))).to eq("a pair")
    end

    it "falls back to the other form when a form is missing" do
      expect(call("pluralize", { "value" => 1, "other" => "guests" })).to eq("guests")
    end
  end

  describe "openUrl" do
    it "hands back a checked URL for the host to render as a link" do
      expect(call("openUrl", { "url" => "https://example.com/menu" }))
        .to eq({ "openUrl" => "https://example.com/menu" })
    end

    it "refuses a scheme that would let a payload run code" do
      expect { call("openUrl", { "url" => "javascript:alert(1)" }) }
        .to raise_error(A2ui::ExpressionError, /URL_BLOCKED/)
    end
  end

  describe "#register" do
    it "adds a function a custom catalog declares" do
      functions.register("shout") { |args, _| args["value"].to_s.upcase }

      expect(call("shout", { "value" => "hi" })).to eq("HI")
      expect(functions).to be_registered("shout")
    end
  end
end
