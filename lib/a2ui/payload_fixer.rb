# frozen_string_literal: true

require "json"

module A2ui
  # Parses a model's JSON, forgiving the mistakes models actually make.
  #
  # Two of them come up often enough to be worth handling rather than
  # bouncing back for a retry: curly quotes picked up from prose, and a
  # trailing comma before a closing bracket. Anything else is a real parse
  # failure and is reported as one.
  module PayloadFixer
    SMART_QUOTES = { "“" => '"', "”" => '"', "‘" => "'", "’" => "'" }.freeze

    module_function

    # @param payload [String] raw JSON from a model
    # @return [Array<Hash>] the messages, always as a list
    # @raise [ParseError] when the payload cannot be parsed even after fixes
    def parse(payload)
      normalized = normalize_smart_quotes(payload)

      begin
        wrap(JSON.parse(normalized))
      rescue JSON::ParserError => e
        repaired = remove_trailing_commas(normalized)
        raise ParseError, "Failed to parse A2UI JSON: #{e.message}" if repaired == normalized

        begin
          wrap(JSON.parse(repaired))
        rescue JSON::ParserError => retry_error
          raise ParseError, "Failed to parse A2UI JSON: #{retry_error.message}"
        end
      end
    end

    # @api private
    def wrap(parsed)
      case parsed
      when Array then parsed
      when Hash then [ parsed ]
      else
        raise ParseError, "A2UI payload must be an object or an array of objects, got #{parsed.class}."
      end
    end

    # @api private
    def normalize_smart_quotes(json_string)
      json_string.gsub(/[“”‘’]/) { |quote| SMART_QUOTES.fetch(quote) }
    end

    # Drops commas that sit immediately before a closing bracket. The scan is
    # string-aware: a comma inside a string value is part of the text, and
    # rewriting it would quietly corrupt the model's content rather than fix
    # its syntax.
    #
    # @api private
    def remove_trailing_commas(json_string)
      characters = json_string.chars
      repaired = +""
      in_string = false
      escaped = false

      characters.each_with_index do |character, index|
        if in_string
          repaired << character
          if escaped
            escaped = false
          elsif character == "\\"
            escaped = true
          elsif character == '"'
            in_string = false
          end
          next
        end

        in_string = true if character == '"'
        next if character == "," && closes_next?(characters, index)

        repaired << character
      end

      repaired
    end

    # @api private
    def closes_next?(characters, index)
      cursor = index + 1
      cursor += 1 while cursor < characters.length && characters[cursor].match?(/\s/)

      cursor < characters.length && [ "]", "}" ].include?(characters[cursor])
    end
  end
end
