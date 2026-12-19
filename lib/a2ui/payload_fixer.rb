# frozen_string_literal: true

require "json"

module A2ui
  # Parses a model's JSON, forgiving the mistakes models actually make: a
  # trailing comma, a raw line break or tab inside a string, backticks left
  # around the payload, and curly quotes where JSON wants straight ones.
  # Anything else is a real parse failure and is reported as one.
  module PayloadFixer
    SMART_QUOTES = { "“" => '"', "”" => '"', "‘" => "'", "’" => "'" }.freeze

    # A model wrapping a long line breaks these mid-word. Nothing they name
    # holds a line break, so one is dropped rather than kept as content.
    IDENTIFIER_KEYS = %w[id component child surfaceId catalogId @catalogId componentId].freeze

    # Where a message carries the application's data, by the key above it.
    DATA_KEYS = { "updateDataModel" => "value", "createSurface" => "dataModel" }.freeze

    module_function

    # @param payload [String] raw JSON from a model
    # @return [Array<Hash>] the messages, always as a list
    # @raise [ParseError] when the payload cannot be parsed even after fixes
    def parse(payload)
      text = payload.strip.gsub(/\A`+|`+\z/, "").strip

      tidy(wrap(read(text)))
    end

    # Curly quotes are straightened only when the text does not parse as it
    # is, so one inside a string of valid JSON stays the model's content.
    #
    # @api private
    def read(text)
      lenient(text)
    rescue JSON::ParserError => e
      straight = normalize_smart_quotes(text)
      raise ParseError, "Failed to parse A2UI JSON: #{e.message}" if straight == text

      begin
        lenient(straight)
      rescue JSON::ParserError => retry_error
        raise ParseError, "Failed to parse A2UI JSON: #{retry_error.message}"
      end
    end

    # @api private
    def lenient(text)
      JSON.parse(text, allow_trailing_comma: true, allow_control_characters: true)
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

    # Drops line breaks from keys and identifiers outside the data model, and
    # refuses a number JSON could not write back out, such as 1e400.
    #
    # @api private
    def tidy(value, parent: nil, data: false)
      case value
      when Array
        value.map { |item| tidy(item, data: data) }
      when Hash
        value.to_h do |key, child|
          key = unbroken(key) unless data
          inside = data || DATA_KEYS[parent] == key

          [ key, tidy_property(key, child, data: inside) ]
        end
      when Float
        raise ParseError, "Failed to parse A2UI JSON: a number is out of range." unless value.finite?

        value
      else
        value
      end
    end

    # @api private
    def tidy_property(key, value, data:)
      return tidy(value, parent: key, data: data) if data
      return unbroken(value) if value.is_a?(String) && IDENTIFIER_KEYS.include?(key)
      return value.map { |item| item.is_a?(String) ? unbroken(item) : tidy(item) } if key == "children" && value.is_a?(Array)

      tidy(value, parent: key)
    end

    # @api private
    def unbroken(string)
      string.delete("\r\n")
    end
  end
end
