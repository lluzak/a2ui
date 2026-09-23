# frozen_string_literal: true

require "json"

module A2ui
  module Renderer
    # The protocol's type-conversion rules, applied whenever a bound value has
    # to become something else.
    #
    # A model binds `text` to a path without knowing what is there, so the
    # renderer decides: a number becomes its digits, a missing value becomes
    # empty rather than the word "null", and a structure becomes JSON rather
    # than a Ruby inspection string.
    module Coercion
      module_function

      # @param value [Object]
      # @return [String]
      def to_text(value)
        case value
        when nil then ""
        when String then value
        when true, false, Numeric then value.to_s
        when Hash, Array then JSON.generate(value)
        else value.to_s
        end
      end

      # Truthiness as the protocol defines it, which is not Ruby's: an empty
      # string, an empty list and zero are all false, the way a renderer
      # deciding whether to show something would expect.
      #
      # @param value [Object]
      # @return [Boolean]
      def to_boolean(value)
        case value
        when nil, false then false
        when true then true
        when Numeric then !value.zero?
        when String then !value.empty?
        when Array, Hash then !value.empty?
        else true
        end
      end

      # @param value [Object]
      # @return [Numeric, nil] nil when the value is not a number
      def to_number(value)
        case value
        when Numeric then value
        when String then parse_number(value)
        when true then 1
        when false then 0
        end
      end

      # @api private
      def parse_number(value)
        stripped = value.strip
        return nil if stripped.empty?

        Integer(stripped)
      rescue ArgumentError
        begin
          Float(stripped)
        rescue ArgumentError
          nil
        end
      end
    end
  end
end
