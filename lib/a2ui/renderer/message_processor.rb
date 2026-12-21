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
      attr_reader :catalogs, :functions, :surfaces, :agent_function_responses

      # @param catalogs [Array<Catalog>] the catalogs this renderer can draw
      # @param functions [Functions] the function library bindings may call
      # @param validate [Boolean] check each message against its catalog before
      #   applying it; worth leaving on for payloads from anywhere but your own
      #   agent, which validated them on the way out
      # @param answer_calls [Boolean] run callRendererFunction messages; off
      #   when replaying history, whose calls were answered the first time
      def initialize(catalogs:, functions: Functions.new, validate: true, answer_calls: true)
        @catalogs = Array(catalogs)
        @functions = functions
        @validate = validate
        @answer_calls = answer_calls
        @surfaces = {}
        @function_responses = []
        @agent_function_responses = {}
      end

      # The answers owed to the agent for the callRendererFunction messages
      # processed so far. The protocol wants one per call, refusals included.
      #
      # @return [Array<Hash>] rendererFunctionResponse messages, oldest first;
      #   the processor forgets them once taken
      def take_function_responses
        @function_responses.slice!(0..)
      end

      # @param messages [Array<Hash>, Hash] one message or a list of them
      # @return [Array<Surface>] the surfaces the messages touched, in order,
      #   without repeats
      # @raise [Error] leaving behind no surface the failed list created, so an
      #   agent told of the failure can send the whole payload again
      def process(messages)
        list = messages.is_a?(Array) ? messages : [ messages ]
        before = surfaces.dup

        list.filter_map { |message| apply(message) }.uniq
      rescue Error
        # ponytail: restores which surfaces exist, not what an update did to one
        # that already did; snapshot the surfaces themselves if that matters.
        @surfaces = before
        raise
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
        return call_renderer_function(message, key) if key == Constants::CALL_RENDERER_FUNCTION_KEY

        validate!(message, key)

        case key
        when Constants::CREATE_SURFACE_KEY then create_surface(message[key])
        when Constants::UPDATE_COMPONENTS_KEY then update_components(message[key])
        when Constants::UPDATE_DATA_MODEL_KEY then update_data_model(message[key])
        when Constants::DELETE_SURFACE_KEY then delete_surface(message[key])
        when Constants::AGENT_FUNCTION_RESPONSE_KEY then record_agent_response(message[key])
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

        home = catalog_for_message(message, key) or return
        options = { allow_dangling_references: true, allow_missing_root: true }
        return home.validator.validate!(message, **options) unless mixed?(message[key])

        surface_id = message[key][Constants::SURFACE_ID_KEY]
        several(home).validate!(message, surfaces: { surface_id => home.catalog_id }, **options)
      end

      # Whether a component names its own catalog, which only v1.0 allows.
      def mixed?(body)
        components = body["components"]

        components.is_a?(Array) && components.any? { |component| component.is_a?(Hash) && component.key?("@catalogId") }
      end

      def several(home)
        (@several ||= {})[home.catalog_id] ||= MultiCatalogValidator.new(alongside(home))
      end

      # The catalogs of one protocol version, which is as far as one surface
      # can draw: the surface's own first.
      def alongside(home)
        [ home ] + catalogs.select { |candidate| candidate.version == home.version && candidate != home }
      end

      # A message is checked against the catalog of the surface it addresses,
      # which is the only catalog whose components it may use.
      def catalog_for_message(message, key)
        body = message[key]
        return nil unless body.is_a?(Hash)

        if key == Constants::CREATE_SURFACE_KEY
          body[Constants::CATALOG_ID_KEY] ? catalog(body[Constants::CATALOG_ID_KEY]) : catalogs.first
        elsif key == Constants::AGENT_FUNCTION_RESPONSE_KEY
          catalogs.first
        else
          surfaces[body[Constants::SURFACE_ID_KEY]]&.catalog
        end
      end

      def create_surface(body)
        surface_id = body[Constants::SURFACE_ID_KEY]

        if surfaces.key?(surface_id)
          raise StateError, "Surface #{surface_id.inspect} already exists; delete it before creating it again."
        end

        home = catalog(body[Constants::CATALOG_ID_KEY] || catalogs.first&.catalog_id)
        created = Surface.new(
          id: surface_id,
          catalog: home,
          catalogs: alongside(home),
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

      # Not validated in #apply like the others: a call that fails its schema
      # still owes the agent an INVALID_FUNCTION_CALL answer. Only a call with
      # no id to answer to is rejected outright.
      def call_renderer_function(message, key)
        body = message[key]
        call_id = body["functionCallId"] if body.is_a?(Hash)
        raise ValidationError, "callRendererFunction carries no functionCallId." unless call_id.is_a?(String)
        return nil unless @answer_calls

        outcome = run_for_agent(message, body)
        @function_responses << {
          "version" => Constants::SPECIFICATIONS.fetch(Constants::VERSION_1_0).fetch(:protocol_version),
          Constants::RENDERER_FUNCTION_RESPONSE_KEY => { "functionCallId" => call_id }.merge(outcome)
        }
        nil
      end

      def run_for_agent(message, body)
        call = body["callFunction"]
        catalog_id = call["catalogId"] if call.is_a?(Hash)
        found = catalogs.find { |candidate| candidate.catalog_id == catalog_id }
        return refused("Unknown catalog #{catalog_id.inspect}.") if found.nil?

        found.validator.validate!(message, allow_dangling_references: true, allow_missing_root: true) if @validate

        context = context_for(body[Constants::SURFACE_ID_KEY], found)
        return refused("No surface #{body[Constants::SURFACE_ID_KEY].inspect}.") if context.nil?

        denied = called_names(call, found.specification.call_key).reject { |name| agent_callable?(found, name) }
        return refused("The agent may not call #{denied.join(', ')}.") if denied.any?

        { "value" => context.resolve(call) }
      rescue ValidationError => e
        refused(e.message)
      rescue ExpressionError => e
        { "error" => { "code" => "EXECUTION_ERROR", "message" => e.message } }
      end

      # Without a surface the call runs against an empty data model, as the
      # protocol requires, never against some other surface's data.
      def context_for(surface_id, catalog)
        return surfaces[surface_id]&.context(functions) unless surface_id.nil?

        DataContext.new(data_model: DataModel.new, functions: functions, specification: catalog.specification)
      end

      # ponytail: checks the static calls in the arguments only. A ${...}
      # template is not gated; that matters once a catalog lets the agent
      # call a function that evaluates templates, and the Basic Catalog does not.
      def called_names(node, call_key)
        case node
        when Hash
          own = node[call_key].is_a?(String) ? [ node[call_key] ] : []
          own + node.values.flat_map { |value| called_names(value, call_key) }
        when Array then node.flat_map { |value| called_names(value, call_key) }
        else []
        end
      end

      def agent_callable?(catalog, name)
        definition = catalog.catalog_schema.dig("functions", name)

        definition.is_a?(Hash) &&
          Constants::AGENT_CALLERS.include?(definition["allowedCallers"]) &&
          !definition["requiresUserActivation"] &&
          functions.registered?(name)
      end

      def refused(message)
        { "error" => { "code" => "INVALID_FUNCTION_CALL", "message" => message } }
      end

      # The agent's answer to a callAgentFunction, kept by call id for the
      # host that sent the call to collect.
      def record_agent_response(body)
        agent_function_responses[body["functionCallId"]] = body.slice("value", "error")
        nil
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
