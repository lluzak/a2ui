# frozen_string_literal: true

module A2ui
  module Renderer
    # Applies agent-to-renderer messages to surface state.
    #
    # This is the renderer's half of the protocol: the agent describes changes
    # and this decides what they mean. Everything a host needs to draw is
    # reachable from here afterwards.
    #
    #   processor = A2ui::Renderer::MessageProcessor.new(catalogs: [ catalog ])
    #   processor.process(messages)
    #   processor.surface("booking-1")
    class MessageProcessor
      attr_reader :catalogs, :functions, :surfaces

      # @param catalogs [Array<Catalog>] the catalogs this renderer can draw
      # @param functions [Functions] the function library bindings may call
      # @param validate [Boolean] check each message against its catalog before
      #   applying it; worth leaving on for payloads from anywhere but your own
      #   agent, which validated them on the way out
      def initialize(catalogs:, functions: Functions.new, validate: true)
        @catalogs = Array(catalogs)
        @functions = functions
        @validate = validate
        @surfaces = {}
      end

      # @param messages [Array<Hash>, Hash] one message or a list of them
      # @return [Array<Surface>] the surfaces the messages touched, in order,
      #   without repeats
      def process(messages)
        list = messages.is_a?(Array) ? messages : [ messages ]

        list.filter_map { |message| apply(message) }.uniq
      end

      # @param surface_id [String]
      # @return [Surface, nil]
      def surface(surface_id)
        surfaces[surface_id]
      end

      # @return [Array<Surface>] every live surface, oldest first
      def surface_list
        surfaces.values
      end

      # @param catalog_id [String]
      # @return [Catalog]
      # @raise [StateError] when no catalog with that id was registered
      def catalog(catalog_id)
        found = catalogs.find { |candidate| candidate.catalog_id == catalog_id }
        return found if found

        raise StateError,
          "Unknown catalog #{catalog_id.inspect}. This renderer draws: #{catalogs.map(&:catalog_id).join(', ')}."
      end

      private

      def apply(message)
        raise ValidationError, "Message must be an object, got #{message.class}." unless message.is_a?(Hash)

        key = message_key(message)
        validate!(message, key)

        case key
        when Constants::CREATE_SURFACE_KEY then create_surface(message[key])
        when Constants::UPDATE_COMPONENTS_KEY then update_components(message[key])
        when Constants::UPDATE_DATA_MODEL_KEY then update_data_model(message[key])
        when Constants::DELETE_SURFACE_KEY then delete_surface(message[key])
        end
      end

      # One message carries exactly one instruction. Two would leave the order
      # they apply in up to the renderer, so the protocol forbids it.
      def message_key(message)
        keys = message.keys & Constants::MESSAGE_KEYS

        if keys.size > 1
          raise ValidationError, "Message carries more than one instruction: #{keys.sort.join(', ')}."
        end

        if keys.empty?
          raise ValidationError,
            "Message carries no instruction; expected one of: #{Constants::MESSAGE_KEYS.join(', ')}."
        end

        keys.first
      end

      def validate!(message, key)
        return unless @validate

        catalog_for_message(message, key)
          &.validator
          &.validate!(message, allow_dangling_references: true, allow_missing_root: true)
      end

      # A message is checked against the catalog of the surface it addresses,
      # which is the only catalog whose components it may use.
      def catalog_for_message(message, key)
        body = message[key]
        return nil unless body.is_a?(Hash)

        if key == Constants::CREATE_SURFACE_KEY
          body[Constants::CATALOG_ID_KEY] ? catalog(body[Constants::CATALOG_ID_KEY]) : catalogs.first
        else
          surfaces[body[Constants::SURFACE_ID_KEY]]&.catalog
        end
      end

      def create_surface(body)
        surface_id = body[Constants::SURFACE_ID_KEY]

        if surfaces.key?(surface_id)
          raise StateError, "Surface #{surface_id.inspect} already exists; delete it before creating it again."
        end

        created = Surface.new(
          id: surface_id,
          catalog: catalog(body[Constants::CATALOG_ID_KEY] || catalogs.first&.catalog_id),
          theme: body["theme"],
          send_data_model: body["sendDataModel"] || false
        )
        surfaces[surface_id] = created

        # v1.0 lets a createSurface carry its first components and data, which
        # spares an agent two extra messages for a static surface.
        created.data_model.set("/", body["dataModel"]) if body.key?("dataModel")
        Array(body["components"]).each { |component| created.apply_component(component) }

        created
      end

      def update_components(body)
        target = existing_surface(body)
        Array(body["components"]).each { |component| target.apply_component(component) }
        target
      end

      def update_data_model(body)
        target = existing_surface(body)
        path = body["path"] || "/"

        # The protocol distinguishes a value being set from a key being
        # removed by whether `value` is present, not by its contents - so a
        # message may legitimately set null.
        if body.key?("value")
          target.data_model.set(path, body["value"])
        else
          target.data_model.delete(path)
        end

        target
      end

      def delete_surface(body)
        surfaces.delete(body[Constants::SURFACE_ID_KEY])
      end

      def existing_surface(body)
        surface_id = body[Constants::SURFACE_ID_KEY]
        found = surfaces[surface_id]
        return found if found

        raise StateError, "No surface #{surface_id.inspect}; it must be created before it can be updated."
      end
    end
  end
end
