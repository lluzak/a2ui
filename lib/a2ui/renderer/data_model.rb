# frozen_string_literal: true

module A2ui
  module Renderer
    # The data behind a surface, addressed by JSON pointer.
    #
    # A2UI separates what a surface looks like from what it shows: components
    # bind to paths like `/booking/guests`, and an `updateDataModel` message
    # changes the value without touching the component tree. This is that
    # store.
    #
    # Unlike the JavaScript implementation it holds no signals. A Rails host
    # re-renders and pushes HTML when data changes, so nothing needs to
    # observe a path.
    class DataModel
      NUMERIC_SEGMENT = /\A(?:0|[1-9]\d*)\z/

      # Keys the JavaScript renderer refuses in a path, because assigning to
      # them there can poison Object.prototype. Ruby has no such hazard, but a
      # payload the reference renderer rejects must not quietly succeed here.
      FORBIDDEN_SEGMENTS = %w[__proto__ constructor prototype].freeze

      def initialize(data = {})
        @data = data
      end

      # @return [Object] the whole model
      attr_reader :data

      # @param path [String] a JSON pointer, or "/" for the root
      # @return [Object, nil] the value at that path, or nil when nothing is there
      # @raise [DataError] when the path is malformed
      def get(path)
        raise DataError, "Path cannot be nil." if path.nil?
        return data if root?(path)

        segments(path).reduce(data) do |node, segment|
          value = step(node, segment)
          return nil if value == :missing

          value
        end
      end

      # Writes a value, creating the containers on the way to it.
      #
      # Whether a missing container becomes an object or an array is decided
      # by the segment that follows it: `/rows/0/name` builds an array for
      # `rows` and an object for `0`.
      #
      # @param path [String] a JSON pointer
      # @param value [Object] any JSON value, including nil
      # @return [self]
      # @raise [DataError] when the path runs through a primitive, or indexes
      #   an array with something that is not a number
      def set(path, value)
        raise DataError, "Path cannot be nil." if path.nil?

        if root?(path)
          @data = value
          return self
        end

        parts = segments(path)
        last = parts.pop
        container = descend(parts, last, path)

        assign(container, last, value, path)
        self
      end

      # Removes what is at a path: the key from an object, or the element from
      # an array. Missing paths are left alone.
      #
      # @param path [String] a JSON pointer
      # @return [self]
      def delete(path)
        raise DataError, "Path cannot be nil." if path.nil?

        if root?(path)
          @data = {}
          return self
        end

        parts = segments(path)
        last = parts.pop
        container = parts.empty? ? data : get(pointer(parts))

        case container
        when Hash then container.delete(last)
        when Array then container.delete_at(Integer(last)) if NUMERIC_SEGMENT.match?(last)
        end

        self
      end

      # @param path [String]
      # @return [Boolean] whether anything is stored at this path
      def key?(path)
        return true if root?(path)

        parts = segments(path)
        last = parts.pop
        container = parts.empty? ? data : get(pointer(parts))

        case container
        when Hash then container.key?(last)
        when Array then NUMERIC_SEGMENT.match?(last) && Integer(last) < container.length
        else false
        end
      end

      # @return [Hash] the model as plain data
      def to_h
        data.is_a?(Hash) ? data : { "" => data }
      end

      private

      def root?(path)
        path == "/" || path == ""
      end

      def pointer(parts)
        "/#{parts.join('/')}"
      end

      # Splits a JSON pointer, unescaping `~1` as "/" and `~0` as "~".
      def segments(path)
        path.split("/").reject(&:empty?).map do |segment|
          decoded = segment.gsub("~1", "/").gsub("~0", "~")

          if FORBIDDEN_SEGMENTS.include?(decoded)
            raise DataError.new("Forbidden path segment #{decoded.inspect} in path #{path.inspect}.", path: path)
          end

          decoded
        end
      end

      def step(node, segment)
        case node
        when Array
          return :missing unless NUMERIC_SEGMENT.match?(segment)

          index = Integer(segment)
          index < node.length ? node[index] : :missing
        when Hash
          node.key?(segment) ? node[segment] : :missing
        else
          :missing
        end
      end

      # Walks to the container that will hold the final segment, building
      # anything missing on the way.
      def descend(parts, last, path)
        @data = {} if data.nil?

        parts.each_with_index.reduce(data) do |node, (segment, index)|
          next_segment = parts[index + 1] || last
          child = prepare_child(node, segment, next_segment, path)
          child
        end
      end

      def prepare_child(node, segment, next_segment, path)
        empty_container = NUMERIC_SEGMENT.match?(next_segment) ? [] : {}

        case node
        when Array
          index = array_index(node, segment, path)
          existing = node[index]
          reject_primitive(existing, segment, path)
          node[index] = empty_container if existing.nil?
          node[index]
        when Hash
          existing = node[segment]
          reject_primitive(existing, segment, path)
          node[segment] = empty_container if existing.nil?
          node[segment]
        else
          raise DataError.new(
            "Cannot set path #{path.inspect}: segment #{segment.inspect} is a primitive value.", path: path
          )
        end
      end

      def assign(container, segment, value, path)
        case container
        when Array
          container[array_index(container, segment, path)] = value
        when Hash
          container[segment] = value
        else
          raise DataError.new(
            "Cannot set path #{path.inspect}: it runs through a primitive value.", path: path
          )
        end
      end

      def array_index(_array, segment, path)
        unless NUMERIC_SEGMENT.match?(segment)
          raise DataError.new(
            "Cannot use non-numeric segment #{segment.inspect} on an array in path #{path.inspect}.", path: path
          )
        end

        Integer(segment)
      end

      def reject_primitive(value, segment, path)
        return if value.nil? || value.is_a?(Hash) || value.is_a?(Array)

        raise DataError.new(
          "Cannot set path #{path.inspect}: segment #{segment.inspect} is a primitive value.", path: path
        )
      end
    end
  end
end
