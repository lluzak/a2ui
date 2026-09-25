# frozen_string_literal: true

module A2ui
  module Renderer
    # One component on a surface: an id, a catalog type, and the raw
    # properties the agent sent for it.
    #
    # The properties are kept exactly as they arrived - bindings unresolved -
    # because they are resolved against the data model at render time, and the
    # same component may render several times with different data when it is a
    # list template.
    class Component
      attr_reader :id, :type
      attr_accessor :properties

      # @param id [String]
      # @param type [String] a component name from the catalog
      # @param properties [Hash] everything except id and component
      def initialize(id:, type:, properties: {})
        @id = id
        @type = type
        @properties = properties
      end

      # Builds a component from the shape it has on the wire, where the id and
      # type sit alongside the properties.
      #
      # @param payload [Hash]
      # @return [Component]
      def self.from_payload(payload)
        new(
          id: payload["id"],
          type: payload["component"],
          properties: payload.except("id", "component")
        )
      end

      # @return [Hash] the component as it would appear in a message
      def to_payload
        { "id" => id, "component" => type }.merge(properties)
      end

      def ==(other)
        other.is_a?(Component) && other.id == id && other.type == type && other.properties == properties
      end
      alias_method :eql?, :==

      def hash
        [ id, type, properties ].hash
      end
    end
  end
end
