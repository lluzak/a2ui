# frozen_string_literal: true

require "time"

module A2ui
  module Renderer
    # A single rendered region: its components, its data, and the catalog they
    # are drawn from.
    #
    # A surface is long-lived. An agent creates one and then sends updates to
    # it - replacing a component, changing a value - so the state accumulates
    # here rather than being rebuilt from each message.
    class Surface
      ROOT_ID = Constants::ROOT_ID

      attr_reader :id, :catalog, :catalogs, :theme, :data_model, :components

      # @param id [String] the surface id every message for it carries
      # @param catalog [Catalog] the catalog of a component that names none
      # @param catalogs [Array<Catalog>] those a component may name instead
      # @param theme [Hash] theme parameters from createSurface
      # @param send_data_model [Boolean] whether the client should report its
      #   data model back to the agent on every message
      def initialize(id:, catalog:, catalogs: [ catalog ], theme: {}, send_data_model: false)
        @id = id
        @catalog = catalog
        @catalogs = catalogs
        @theme = theme || {}
        @send_data_model = send_data_model
        @data_model = DataModel.new({})
        @components = {}
      end

      # @return [Boolean]
      def send_data_model?
        @send_data_model
      end

      # @return [Catalog, nil] the catalog a component names, or the surface's
      def catalog_for(component)
        catalog_id = component.properties["@catalogId"]

        catalog_id.nil? ? catalog : catalogs.find { |candidate| candidate.catalog_id == catalog_id }
      end

      # @param component_id [String]
      # @return [Component, nil]
      def component(component_id)
        components[component_id]
      end

      # @return [Component, nil] the component the surface draws from
      def root
        component(ROOT_ID)
      end

      # @return [Boolean] whether the surface has enough to render
      def renderable?
        !root.nil?
      end

      # Adds a component, or updates the one already under that id.
      #
      # A component whose type changed is replaced rather than merged: a Text
      # that becomes a Button keeps nothing of what it was.
      #
      # @param payload [Hash] the component as it arrived
      # @return [Component]
      # @raise [ValidationError] when the payload has no id, or names no type
      #   and none is already known
      def apply_component(payload)
        id = payload["id"]
        raise ValidationError, "Component #{payload['component'].inspect} is missing an id." if id.nil?

        type = payload["component"]
        existing = components[id]

        if existing.nil? && type.nil?
          raise ValidationError, "Cannot create component #{id.inspect} without a component type."
        end

        if existing && (type.nil? || type == existing.type)
          existing.properties = payload.except("id", "component")
          existing
        else
          components[id] = Component.from_payload(payload)
        end
      end

      # @param component_id [String]
      # @return [Component, nil] the component that was removed
      def remove_component(component_id)
        components.delete(component_id)
      end

      # A data context rooted at the surface, which is where rendering starts.
      #
      # @param functions [Functions]
      # @return [DataContext]
      def context(functions)
        DataContext.new(data_model: data_model, path: "/", functions: functions,
          specification: Specification.for(catalog.version))
      end

      # @return [Hash] the data the renderer holds, as the client would report it
      def data
        data_model.data
      end

      # Builds the event that reports an interaction back to the agent.
      #
      # The action's context is resolved here, from the component's own
      # definition and the data as it stands now - never from whatever the
      # browser posted. A rendered surface is public: its markup can be edited
      # before it comes back, so the only trustworthy source for what an
      # action means is the payload the agent sent.
      #
      # @param component_id [String] the component the user interacted with
      # @param action_name [String] the action they triggered, which must be
      #   the one that component declares
      # @param functions [Functions]
      # @param protocol_version [String] the version string for the event
      # @param timestamp [Time]
      # @return [Hash] a renderer-to-agent action event
      # @raise [StateError] when the component or its action is not there
      # @raise [ValidationError] when the name does not match what it declares
      def action_event(component_id:, action_name:, functions: Functions.new,
        protocol_version: nil, timestamp: Time.now)
        source = component(component_id)
        raise StateError, "No component #{component_id.inspect} on surface #{id.inspect}." if source.nil?

        declared = source.properties["action"]
        raise StateError, "Component #{component_id.inspect} declares no action." unless declared.is_a?(Hash)

        event = context(functions).resolve_action(declared)["event"]
        raise StateError, "Component #{component_id.inspect} declares no event to report." unless event.is_a?(Hash)

        unless event["name"].to_s == action_name.to_s
          raise ValidationError,
            "Component #{component_id.inspect} declares action #{event['name'].inspect}, not #{action_name.inspect}."
        end

        {
          "version" => protocol_version || Specification.for(catalog.version).protocol_version,
          Constants::ACTION_KEY => {
            "name" => event["name"],
            "surfaceId" => id,
            "sourceComponentId" => component_id,
            "timestamp" => timestamp.utc.iso8601,
            "context" => event["context"] || {}
          }.compact
        }
      end

      # Writes what the user typed back into the data model.
      #
      # Field names are the JSON pointers they were rendered with, so a
      # submission maps onto the data model directly - the server-rendered
      # equivalent of the two-way binding a browser renderer does live.
      #
      # @param fields [Hash{String => Object}] pointer to submitted value
      # @return [self]
      def apply_fields(fields)
        (fields || {}).each do |pointer, value|
          next unless pointer.to_s.start_with?("/")

          data_model.set(pointer.to_s, value)
        end

        self
      end
    end
  end
end
