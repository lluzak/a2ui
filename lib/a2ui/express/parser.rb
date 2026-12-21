# frozen_string_literal: true

module A2ui
  # A2UI Express: the compact notation a model can write instead of wire JSON.
  # The grammar is upstream's data/specification/inference_formats/express/Express.g4.
  module Express
    # A data path such as `$/user/name`, holding the text after the `$`.
    Path = Struct.new(:path)
    # A reference to a variable assigned in the same block.
    Variable = Struct.new(:name)
    # The `_` placeholder that skips a positional argument.
    Skipped = Struct.new(:placeholder)
    # A component or function call such as `Text("Hi", variant="h1")`.
    Call = Struct.new(:name, :args, :kwargs)
    # A check such as `?required` or `?length(min=1)`.
    Check = Struct.new(:name, :args)
    # `target = value`, where the target is a variable or a `$/path`.
    Assignment = Struct.new(:target, :value)
    # An expression standing as a statement of its own, such as `surface("s1")`.
    Statement = Struct.new(:value)

    # Reads Express source into statements whose values are literals (strings,
    # numbers, booleans, nil, arrays, hashes) or the node structs above.
    #
    # Hand-written rather than generated: there is no maintained ANTLR runtime
    # for Ruby, and the grammar is small. The lexer follows ANTLR's rule, so the
    # longest match wins and a tie goes to the rule declared first; that is
    # what makes `true` a boolean but `trueish` an identifier.
    class Parser
      IDENTIFIER = /[\p{XID_Start}_][\p{XID_Continue}]*/

      # In the grammar's order, implicit literal tokens first.
      TOKENS = [
        [ :punctuation, /[=\[\]{},:()]/ ],
        [ :skipped, /_/ ],
        [ :null, /null/ ],
        [ :raw_triple_string, /[rR]"""(.*?)"""/m ],
        [ :triple_string, /"""((?:\\.|[^\\])*?)"""/m ],
        [ :raw_string, /[rR]"([^\r\n"]*)"/ ],
        [ :string, /"((?:\\.|[^\\])*?)"/m ],
        [ :path, %r{\$[a-zA-Z0-9_/]*} ],
        [ :check, /\?#{IDENTIFIER}/ ],
        [ :number, /[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?/ ],
        [ :boolean, /true|false/ ],
        [ :identifier, IDENTIFIER ],
        [ :system_identifier, /@#{IDENTIFIER}/ ],
        [ :ignored, %r{(?:#|//)[^\r\n]*|/\*.*?\*/|;|[ \t\r\n]+}m ]
      ].map { |type, pattern| [ type, Regexp.new("\\G(?:#{pattern.source})", pattern.options) ] }.freeze

      Token = Struct.new(:type, :text, :value, :line, :column)

      # @param source [String] the contents of one block
      # @return [Array<Assignment, Statement>]
      # @raise [ParseError] at the first character or token the grammar rejects
      def self.parse(source)
        new(source).program
      end

      def initialize(source)
        @source = source.to_s
        @tokens = tokenize
        @index = 0
      end

      def program
        statements = []
        statements << statement until peek.type == :eof
        statements
      end

      private

      def statement
        if %i[identifier path].include?(peek.type) && punctuation?(peek(1), "=")
          target = advance.text
          advance
          Assignment.new(target, expression)
        else
          Statement.new(expression)
        end
      end

      def expression
        token = peek

        case token.type
        when :punctuation
          return array if token.text == "["
          return map if token.text == "{"
        when :path then return Path.new(advance.text[1..])
        when :check then return check
        when :identifier, :system_identifier
          return call if punctuation?(peek(1), "(")
          return Variable.new(advance.text) if token.type == :identifier
        when :skipped
          advance
          return Skipped.new
        when :string, :triple_string, :raw_string, :raw_triple_string, :number, :boolean, :null
          return advance.value
        end

        fail_at(token, "expected an expression")
      end

      def array
        list("[", "]") { expression }
      end

      def map
        list("{", "}") { map_entry }.to_h
      end

      def map_entry
        key = peek
        fail_at(key, "expected a map key") unless %i[identifier string raw_string triple_string raw_triple_string].include?(key.type)

        advance
        expect(":")
        [ key.type == :identifier ? key.text : key.value, expression ]
      end

      def check
        name = advance.text[1..]
        args = punctuation?(peek, "(") ? list("(", ")") { expression } : []
        Check.new(name, args)
      end

      def call
        name = advance.text
        args = []
        kwargs = {}

        list("(", ")") do
          if peek.type == :identifier && punctuation?(peek(1), "=")
            key = advance.text
            advance
            kwargs[key] = expression
          else
            args << expression
          end
        end

        Call.new(name, args, kwargs)
      end

      # `open (item (, item)* ,?)? close`: a comma only ever follows an item.
      def list(open, close)
        expect(open)
        items = []

        until punctuation?(peek, close)
          items << yield
          break unless punctuation?(peek, ",")

          advance
        end

        expect(close)
        items
      end

      def expect(text)
        token = peek
        fail_at(token, "expected '#{text}'") unless punctuation?(token, text)

        advance
      end

      def punctuation?(token, text)
        token.type == :punctuation && token.text == text
      end

      def peek(offset = 0)
        @tokens[@index + offset] || @tokens.last
      end

      def advance
        token = peek
        @index += 1
        token
      end

      def fail_at(token, message)
        found = token.type == :eof ? "end of input" : "'#{token.text}'"
        raise ParseError, "Syntax error at line #{token.line}:#{token.column}: #{message}, found #{found}."
      end

      def tokenize
        tokens = []
        position = 0
        line = 1
        line_start = 0

        while position < @source.length
          type, match = longest_match(position)
          column = position - line_start

          if match.nil?
            raise ParseError, "Syntax error at line #{line}:#{column}: unexpected character " \
              "#{@source[position].inspect}."
          end

          text = match[0]
          tokens << Token.new(type, text, value(type, match, line, column), line, column) unless type == :ignored

          newlines = text.count("\n")
          if newlines.positive?
            line += newlines
            line_start = position + text.rindex("\n") + 1
          end
          position = match.end(0)
        end

        tokens << Token.new(:eof, "", nil, line, position - line_start)
      end

      def longest_match(position)
        best = nil

        TOKENS.each do |type, pattern|
          match = pattern.match(@source, position)
          next if match.nil? || match[0].empty?

          best = [ type, match ] if best.nil? || match[0].length > best[1][0].length
        end

        best
      end

      def value(type, match, line, column)
        case type
        when :raw_triple_string, :raw_string then match[1]
        when :triple_string then unescape(match[1])
        # A model often opens or closes a string with a stray line break.
        when :string then unescape(match[1].gsub(/\A[\r\n]+|[\r\n]+\z/, ""))
        when :number then number(match[0], line, column)
        when :boolean then match[0] == "true"
        end
      end

      ESCAPES = { "n" => "\n", "r" => "\r", "t" => "\t", "\\" => "\\", '"' => '"' }.freeze

      # Only the escapes the specification lists; any other is kept as written.
      def unescape(text)
        text.gsub(/\\(.)/m) { ESCAPES.fetch(Regexp.last_match(1), Regexp.last_match(0)) }
      end

      # Integer text stays an exact Integer. Ruby's Float() refuses `1.` and
      # `.5`, which the grammar allows, so those are padded first.
      def number(text, line, column)
        value = Float(text.sub(/\A([+-]?)\./, '\10.').sub(/\.(?=[eE]|\z)/, ".0"))
        unless value.finite?
          raise ParseError, "Syntax error at line #{line}:#{column}: number literal #{text} is out of range."
        end

        text.match?(/[.eE]/) ? value : Integer(text, 10)
      end
    end
  end
end
