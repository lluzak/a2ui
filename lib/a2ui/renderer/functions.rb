# frozen_string_literal: true

require "active_support"
require "active_support/number_helper"
require "date"
require "money"
require "time"
require "uri"

module A2ui
  module Renderer
    # The functions a catalog makes available to bindings.
    #
    # A2UI's JSON has no operators - no `+`, no string concatenation, no
    # comparisons. Anything a component needs computed goes through a named
    # function the catalog declares, which is what keeps a payload data rather
    # than code: an agent can only call what the renderer already implements.
    #
    # These are the Basic Catalog's functions. Register your own with
    # {#register} when your catalog declares more.
    class Functions
      # Numbers and dates are formatted through I18n, so a host's locale
      # decides the separators and the month names - the reference renderer
      # gets the same from the browser's Intl. Currencies come from the money gem's ISO 4217 data: symbol,
      # position and decimal count. Plurals stay English-shaped, one form for
      # 1 and another for everything else.
      #
      # Intl's default: at most three decimals, trailing zeros dropped.
      DEFAULT_MAX_DECIMALS = 3

      # A symbol ending in a letter - `CHF`, `kr`, `zł` - needs a space
      # against the digits. `$1.00` does not.
      ALPHABETIC_SYMBOL = /[[:alpha:]]\z/

      # The Unicode TR35 tokens the protocol's `formatDate` takes, mapped onto
      # strftime. I18n.l then puts month and day names in the host's locale.
      # Longest first so `yyyy` wins over `yy`.
      DATE_TOKENS = {
        "yyyy" => "%Y", "yy" => "%y",
        "MMMM" => "%B", "MMM" => "%b", "MM" => "%m", "M" => "%-m",
        "dd" => "%d", "d" => "%-d",
        "EEEE" => "%A", "EEE" => "%a", "E" => "%a",
        "HH" => "%H", "H" => "%-H", "hh" => "%I", "h" => "%-I",
        "mm" => "%M", "ss" => "%S",
        "a" => "%p"
      }.freeze

      DATE_TOKEN_PATTERN = Regexp.union(DATE_TOKENS.keys.sort_by { |token| -token.length })

      # URL schemes a client-side `openUrl` may use. Everything else is
      # refused: a surface comes from a model, and `javascript:` in a link is
      # how a generated interface turns into code execution.
      ALLOWED_URL_SCHEMES = %w[http https].freeze

      def initialize
        @implementations = {}
        register_basic_catalog
      end

      # @param name [String] the function name, as the catalog declares it
      # @yieldparam args [Hash] the resolved arguments
      # @yieldparam context [DataContext] the calling context
      # @return [self]
      def register(name, &implementation)
        @implementations[name.to_s] = implementation
        self
      end

      # @param name [String]
      # @return [Boolean]
      def registered?(name)
        @implementations.key?(name.to_s)
      end

      # @return [Array<String>] every function name available
      def names
        @implementations.keys.sort
      end

      # Invokes a function by name.
      #
      # @param name [String]
      # @param args [Hash] arguments, already resolved
      # @param context [DataContext]
      # @return [Object]
      # @raise [ExpressionError] when the function is unknown or fails
      def call(name, args, context = nil)
        implementation = @implementations[name.to_s]

        if implementation.nil?
          raise ExpressionError.new(
            "Unknown function #{name.inspect}. This catalog provides: #{names.join(', ')}.", expression: name
          )
        end

        implementation.call(args || {}, context)
      rescue ExpressionError
        raise
      rescue StandardError => e
        raise ExpressionError.new("Function #{name.inspect} failed: #{e.message}", expression: name)
      end

      private

      def register_basic_catalog
        register_arithmetic
        register_comparison
        register_logic
        register_strings
        register_validation
        register_formatting
        register_actions
      end

      def register_arithmetic
        register("add") { |args, _| number(args["a"]) + number(args["b"]) }
        register("subtract") { |args, _| number(args["a"]) - number(args["b"]) }
        register("multiply") { |args, _| number(args["a"]) * number(args["b"]) }
        register("divide") { |args, _| divide(args["a"], args["b"]) }
      end

      def register_comparison
        register("equals") { |args, _| args["a"] == args["b"] }
        register("notEquals") { |args, _| args["a"] != args["b"] }
        register("greaterThan") { |args, _| compare(args["a"], args["b"])&.positive? || false }
        register("lessThan") { |args, _| compare(args["a"], args["b"])&.negative? || false }
      end

      def register_logic
        register("and") { |args, _| Array(args["values"]).all? { |value| Coercion.to_boolean(value) } }
        register("or") { |args, _| Array(args["values"]).any? { |value| Coercion.to_boolean(value) } }
        register("not") { |args, _| !Coercion.to_boolean(args["value"]) }
      end

      def register_strings
        register("contains") { |args, _| text(args["string"]).include?(text(args["substring"])) }
        register("startsWith") { |args, _| text(args["string"]).start_with?(text(args["prefix"])) }
        register("endsWith") { |args, _| text(args["string"]).end_with?(text(args["suffix"])) }
      end

      def register_validation
        register("required") { |args, _| present?(args["value"]) }
        register("regex") { |args, _| matches_pattern?(args["value"], args["pattern"]) }
        register("length") { |args, _| within_length?(args["value"], args["min"], args["max"]) }
        register("numeric") { |args, _| within_range?(args["value"], args["min"], args["max"]) }
        register("email") { |args, _| /\A[\w.%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\z/.match?(text(args["value"])) }
      end

      def register_formatting
        register("formatString") { |args, context| format_string(args["value"], context) }
        register("formatNumber") { |args, _| format_number(args["value"], args["decimals"], args["grouping"]) }
        register("formatCurrency") { |args, _| format_currency(args) }
        register("formatDate") { |args, _| format_date(args["value"], args["format"]) }
        register("pluralize") { |args, _| pluralize(args) }
      end

      def register_actions
        # A server-rendered surface cannot open a window itself. The URL is
        # checked and handed back so the host can render it as a link, which
        # is the closest honest equivalent.
        register("openUrl") { |args, _| { "openUrl" => safe_url(args["url"]) } }
      end

      # --- helpers -------------------------------------------------------

      def number(value)
        Coercion.to_number(value) || 0
      end

      def text(value)
        Coercion.to_text(value)
      end

      def present?(value)
        case value
        when nil then false
        when String then !value.empty?
        when Array, Hash then !value.empty?
        else true
        end
      end

      def divide(left, right)
        numerator = Coercion.to_number(left)
        denominator = Coercion.to_number(right)
        return Float::NAN if numerator.nil? || denominator.nil?
        return Float::INFINITY if denominator.zero?

        numerator.fdiv(denominator)
      end

      # Comparisons only mean something between two values of the same shape.
      # Anything else answers "not greater, not less" rather than raising, so
      # one stale binding cannot take down a whole surface.
      def compare(left, right)
        left_number = Coercion.to_number(left)
        right_number = Coercion.to_number(right)
        return left_number <=> right_number if left_number && right_number
        return text(left) <=> text(right) if left.is_a?(String) && right.is_a?(String)

        nil
      end

      def matches_pattern?(value, pattern)
        Regexp.new(pattern.to_s).match?(text(value))
      rescue RegexpError => e
        raise ExpressionError.new("Invalid regex pattern #{pattern.inspect}: #{e.message}", expression: "regex")
      end

      def within_length?(value, minimum, maximum)
        length = value.is_a?(String) || value.is_a?(Array) ? value.length : 0
        minimum = Coercion.to_number(minimum)
        maximum = Coercion.to_number(maximum)

        return false if minimum && length < minimum
        return false if maximum && length > maximum

        true
      end

      def within_range?(value, minimum, maximum)
        number = Coercion.to_number(value)
        return false if number.nil?

        minimum = Coercion.to_number(minimum)
        maximum = Coercion.to_number(maximum)

        return false if minimum && number < minimum
        return false if maximum && number > maximum

        true
      end

      # Resolves a `${...}` template. Each hole is parsed into a binding or a
      # call and resolved against the calling context, so a template can reach
      # the same data a component property could.
      def format_string(template, context)
        parts = Expression.parse(text(template), specification: context&.specification)

        parts.map { |part| context ? context.resolve_text(part) : Coercion.to_text(part) }.join
      end

      def format_number(value, decimals, grouping)
        number = Coercion.to_number(value)
        return "" if number.nil?

        decimals = Coercion.to_number(decimals)

        ActiveSupport::NumberHelper.number_to_rounded(
          number,
          precision: decimals&.to_i || DEFAULT_MAX_DECIMALS,
          strip_insignificant_zeros: decimals.nil?,
          # number_to_rounded does not group by default; formatNumber does.
          delimiter: grouping == false ? "" : I18n.t(:"number.format.delimiter")
        )
      end

      def format_currency(args)
        number = Coercion.to_number(args["value"])
        return "" if number.nil?

        code = text(args["currency"]).upcase
        currency = currency_for(code)
        unit = currency&.symbol || code
        pattern = currency_pattern(currency, unit)
        options = {
          unit: unit,
          precision: Coercion.to_number(args["decimals"])&.to_i || currency&.exponent || 2,
          format: pattern,
          negative_format: "-#{pattern}"
        }
        options[:delimiter] = "" if args["grouping"] == false

        ActiveSupport::NumberHelper.number_to_currency(number, options)
      end

      # An unknown code is not an error: it comes from a model, and showing it
      # beside the amount says more than a blank or a raised exception does.
      def currency_for(code)
        return nil if code.empty?

        Money::Currency.new(code)
      rescue Money::Currency::UnknownCurrency
        nil
      end

      def currency_pattern(currency, unit)
        return "%n" if unit.empty?
        return "%n %u" if currency && !currency.symbol_first?

        unit.match?(ALPHABETIC_SYMBOL) ? "%u %n" : "%u%n"
      end

      def format_date(value, pattern)
        time = parse_time(value)
        return "" if time.nil?

        return time.iso8601 if pattern.nil? || text(pattern) == "ISO"

        I18n.l(time, format: strftime_pattern(text(pattern)))
      end

      def parse_time(value)
        case value
        when nil, "" then nil
        when Time then value
        when DateTime, Date then value.to_time
        when Numeric then Time.at(value / 1000.0).utc
        else Time.parse(value.to_s).utc
        end
      rescue ArgumentError, TypeError
        nil
      end

      def strftime_pattern(pattern)
        pattern.gsub(DATE_TOKEN_PATTERN) { |token| DATE_TOKENS.fetch(token, token) }
      end

      def pluralize(args)
        count = Coercion.to_number(args["value"])
        key = count == 1 ? "one" : "other"
        form = args[key]
        form = args["other"] if form.nil?

        text(form)
      end

      def safe_url(url)
        parsed = URI.parse(text(url))

        unless ALLOWED_URL_SCHEMES.include?(parsed.scheme)
          raise ExpressionError.new("Unsupported URL scheme in #{url.inspect}.", expression: "openUrl")
        end

        parsed.to_s
      rescue URI::InvalidURIError
        raise ExpressionError.new("Invalid URL #{url.inspect}.", expression: "openUrl")
      end
    end
  end
end
