# frozen_string_literal: true

module A2ui
  module Renderer
    # Parses the small expression language A2UI templates use.
    #
    # A2UI has no operators in its JSON - a binding is either a literal, a
    # `{"path": ...}`, or a `{"call": ..., "args": ...}` (`@path` and `@call`
    # in v1.0). To let a model write readable text, the Basic Catalog's
    # `formatString` accepts a template with `${...}` holes, and each hole is
    # one of those three things spelled out in source form:
    #
    #   "Table for ${/booking/guests} at ${formatDate(value: /booking/at)}"
    #
    # This turns such a template into the parts a data context can resolve.
    module Expression
      MAX_DEPTH = 10
      IDENTIFIER = /[A-Za-z0-9_]/
      PATH_CHARACTER = %r{[A-Za-z0-9/._-]}
      NUMBER_CHARACTER = /[0-9.]/

      module_function

      # Splits a template into literal strings and unresolved dynamic values.
      #
      # @param input [String]
      # @param depth [Integer]
      # @param specification [Specification, nil] whose keys the bindings and
      #   calls are spelled with; the default version's when nil
      # @return [Array<String, Hash>] the parts, in order
      # @raise [ExpressionError] on an unclosed or malformed hole
      def parse(input, depth: 0, specification: nil)
        specification ||= Specification.for(Constants::DEFAULT_VERSION)
        raise ExpressionError, "Maximum expression depth reached." if depth > MAX_DEPTH
        return [ input ] if input.nil? || !input.include?("${")

        parts = []
        scanner = Scanner.new(input)

        until scanner.end?
          if scanner.matches?("${")
            scanner.advance(2)
            parts << parse_expression(extract_hole(scanner), depth: depth + 1, specification: specification)
          elsif scanner.escaped_hole?
            scanner.advance(3)
            parts << "${"
          else
            parts << scanner.take_until_hole
          end
        end

        parts.reject { |part| part.nil? || part == "" }
      end

      # Parses one expression - the inside of a `${...}` hole.
      #
      # @param source [String]
      # @param depth [Integer]
      # @param specification [Specification, nil] as for {parse}
      # @return [String, Numeric, true, false, Hash] a literal, a
      #   `{"path" => ...}` binding, or a `{"call" => ..., "args" => ...}`
      # @raise [ExpressionError]
      def parse_expression(source, depth: 0, specification: nil)
        specification ||= Specification.for(Constants::DEFAULT_VERSION)
        trimmed = source.to_s.strip
        return "" if trimmed.empty?

        scanner = Scanner.new(trimmed)
        value = parse_value(scanner, depth, specification)

        unless scanner.end?
          raise ExpressionError.new(
            "Unexpected characters at end of expression: #{scanner.rest.inspect}", expression: trimmed
          )
        end

        value
      end

      # @api private
      def parse_value(scanner, depth, specification)
        scanner.skip_whitespace
        return "" if scanner.end?

        if scanner.matches?("${")
          scanner.advance(2)
          return parse_expression(extract_hole(scanner), depth: depth + 1, specification: specification)
        end

        return parse_string(scanner) if [ "'", '"' ].include?(scanner.peek)
        return parse_number(scanner) if scanner.peek.match?(/[0-9]/)
        return true if scanner.keyword?("true")
        return false if scanner.keyword?("false")
        # A null literal resolves to empty text, matching the reference parser.
        return "" if scanner.keyword?("null")

        token = scanner.take_while(PATH_CHARACTER)
        scanner.skip_whitespace

        return parse_call(token, scanner, depth, specification) if scanner.peek == "("
        return "" if token.empty?

        { specification.path_key => token }
      end

      # @api private
      def parse_call(name, scanner, depth, specification)
        scanner.advance
        scanner.skip_whitespace
        args = {}

        until scanner.end? || scanner.peek == ")"
          argument = scanner.take_while(IDENTIFIER)
          scanner.skip_whitespace

          unless scanner.consume(":")
            raise ExpressionError.new(
              "Expected ':' after argument #{argument.inspect} in function #{name.inspect}.", expression: name
            )
          end

          scanner.skip_whitespace
          args[argument] = parse_value(scanner, depth, specification)
          scanner.skip_whitespace
          next unless scanner.peek == ","

          scanner.advance
          scanner.skip_whitespace
        end

        unless scanner.consume(")")
          raise ExpressionError.new(
            "Expected ')' after the arguments of #{name.inspect}.", expression: name
          )
        end

        { specification.call_key => name, "args" => args }
      end

      # Reads to the `}` that closes a hole, counting nested braces and
      # skipping anything inside quotes.
      #
      # @api private
      def extract_hole(scanner)
        start = scanner.position
        depth = 1

        while !scanner.end? && depth.positive?
          character = scanner.advance

          case character
          when "{" then depth += 1
          when "}" then depth -= 1
          when "'", '"' then scanner.skip_string(character)
          end
        end

        raise ExpressionError, "Unclosed interpolation: missing '}'." if depth.positive?

        scanner.slice(start, scanner.position - 1)
      end

      # @api private
      def parse_string(scanner)
        quote = scanner.advance
        value = +""

        until scanner.end?
          character = scanner.advance

          if character == "\\"
            value << unescape(scanner.advance)
          elsif character == quote
            break
          else
            value << character
          end
        end

        value
      end

      # @api private
      def unescape(character)
        case character
        when "n" then "\n"
        when "t" then "\t"
        when "r" then "\r"
        else character
        end
      end

      # @api private
      def parse_number(scanner)
        literal = scanner.take_while(NUMBER_CHARACTER)

        literal.include?(".") ? Float(literal) : Integer(literal)
      rescue ArgumentError
        raise ExpressionError, "Invalid number literal #{literal.inspect}."
      end

      # A cursor over an expression string.
      class Scanner
        attr_reader :input, :position

        def initialize(input)
          @input = input
          @position = 0
        end

        def end?
          position >= input.length
        end

        def peek(offset = 0)
          input[position + offset] || "\0"
        end

        def advance(count = 1)
          taken = input[position, count].to_s
          @position += count
          taken
        end

        def rest
          input[position..].to_s
        end

        def slice(from, to)
          input[from...to].to_s
        end

        def matches?(text)
          input[position, text.length] == text
        end

        def escaped_hole?
          peek == "\\" && peek(1) == "$" && peek(2) == "{"
        end

        def consume(character)
          return false unless peek == character

          advance
          true
        end

        # Matches a bare word, so `truest` is not read as `true`.
        def keyword?(word)
          return false unless matches?(word)
          return false if peek(word.length).match?(IDENTIFIER)

          advance(word.length)
          true
        end

        def take_while(pattern)
          start = position
          advance while !end? && peek.match?(pattern)
          slice(start, position)
        end

        def take_until_hole
          start = position
          advance while !end? && !matches?("${") && !escaped_hole?
          slice(start, position)
        end

        def skip_whitespace
          advance while !end? && peek.match?(/\s/)
        end

        def skip_string(quote)
          until end?
            character = advance
            return if character == quote

            advance if character == "\\"
          end
        end
      end
    end
  end
end
