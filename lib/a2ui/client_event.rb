# frozen_string_literal: true

require "json"
require "json_schemer"

module A2ui
  # Events a renderer sends back to the agent: an action, a client-side error,
  # or (v1.0) a request to run a function.
  #
  # Untrusted input. Validated against the protocol schema before it is read,
  # and exposed as data; {Action#to_prompt} belongs in a user turn, never the
  # system prompt.
  module ClientEvent
    # A person interacted with a component.
    class Action
      attr_reader :name, :surface_id, :source_component_id, :timestamp, :context, :user_message, :payload

      def initialize(payload)
        @payload = payload
        body = payload.fetch(Constants::ACTION_KEY)
        @name = body["name"]
        @surface_id = body["surfaceId"]
        @source_component_id = body["sourceComponentId"]
        @timestamp = body["timestamp"]
        @context = body["context"] || {}
        @user_message = body["userMessage"]
      end

      def action?
        true
      end

      def error?
        false
      end

      # A one-line description for feeding back to the model.
      #
      # The values inside came from the renderer, so this is untrusted input:
      # it belongs in a user turn, not in the system prompt.
      #
      # @return [String]
      def to_prompt
        description = user_message.to_s.empty? ? "triggered #{name.inspect}" : user_message
        details = context.empty? ? "" : " with #{JSON.generate(context)}"

        "The user #{description} on component #{source_component_id.inspect} " \
          "of surface #{surface_id.inspect}#{details}."
      end
    end

    # The renderer could not apply something the agent sent.
    class Error
      attr_reader :code, :surface_id, :message, :path, :payload

      def initialize(payload)
        @payload = payload
        body = payload.fetch(Constants::ERROR_KEY)
        @code = body["code"]
        @surface_id = body["surfaceId"]
        @message = body["message"]
        @path = body["path"]
      end

      def action?
        false
      end

      def error?
        true
      end

      # @return [Boolean] whether the renderer rejected the payload as invalid
      def validation_failure?
        code == "VALIDATION_FAILED"
      end

      # @return [String]
      def to_prompt
        location = path.nil? ? "" : " at #{path}"

        "The renderer reported #{code}#{location} on surface #{surface_id.inspect}: #{message}"
      end
    end

    # The renderer asked the agent to run a function on its behalf (v1.0).
    class FunctionCall
      attr_reader :surface_id, :function_call_id, :name, :arguments, :payload

      def initialize(payload)
        @payload = payload
        body = payload.fetch(Constants::CALL_AGENT_FUNCTION_KEY)
        @surface_id = body["surfaceId"]
        @function_call_id = body["functionCallId"]
        call = body["callFunction"] || {}
        @name = call["call"] || call["name"]
        @arguments = call["args"] || {}
      end

      def action?
        false
      end

      def error?
        false
      end

      # @return [String]
      def to_prompt
        "The renderer asked the agent to run #{name.inspect} with #{JSON.generate(arguments)}."
      end
    end

    # Validates and wraps renderer-to-agent payloads.
    class Parser
      JSON_SCHEMA_DRAFT = "https://json-schema.org/draft/2020-12/schema"

      EVENT_TYPES = {
        Constants::ACTION_KEY => Action,
        Constants::ERROR_KEY => Error,
        Constants::CALL_AGENT_FUNCTION_KEY => FunctionCall
      }.freeze

      # Stands in for a catalog when one is not supplied. The shared types
      # reference the catalog's function definitions, which only matter when
      # validating a function call against a specific catalog.
      PERMISSIVE_CATALOG = { "$defs" => { "anyFunction" => true } }.freeze

      attr_reader :version, :catalog

      # @param version [String] protocol version
      # @param catalog [Catalog, nil] validates function calls against this
      #   catalog's own function definitions when given
      def initialize(version: Constants::DEFAULT_VERSION, catalog: nil)
        @version = Constants.normalize_version(version)
        @catalog = catalog
        @specification = Specification.for(@version)
      end

      # @param payload [Hash, String] one renderer-to-agent event
      # @param validate [Boolean]
      # @return [Action, Error, FunctionCall]
      # @raise [ParseError] when the payload is not JSON or names no known event
      # @raise [ValidationError] when it does not match the protocol schema
      def parse(payload, validate: true)
        event = coerce(payload)
        check!(event) if validate

        key = (event.keys - [ "version" ]).find { |candidate| EVENT_TYPES.key?(candidate) }
        raise ParseError, "Unrecognised renderer-to-agent event: #{event.keys.join(', ')}." if key.nil?

        EVENT_TYPES.fetch(key).new(event)
      end

      # @param payloads [Array<Hash>, Hash, String]
      # @return [Array<Action, Error, FunctionCall>]
      def parse_all(payloads, validate: true)
        list = payloads.is_a?(Array) ? payloads : [ payloads ]

        list.map { |payload| parse(payload, validate: validate) }
      end

      private

      def coerce(payload)
        case payload
        when Hash then payload
        when String then JSON.parse(payload)
        else raise ParseError, "Renderer-to-agent event must be a Hash or JSON string, got #{payload.class}."
        end
      rescue JSON::ParserError => e
        raise ParseError, "Failed to parse renderer-to-agent event: #{e.message}"
      end

      def check!(event)
        errors = schemer.validate(event).map do |error|
          pointer = error["data_pointer"].to_s
          ErrorDetail.new(pointer.empty? ? "root" : pointer.tr("/", "."), "invalid_value", error["error"])
        end

        return if errors.empty?

        raise ValidationError.new("Invalid renderer-to-agent event: #{errors.first.message}", details: errors)
      end

      def schemer
        @schemer ||= begin
          schema = @specification.renderer_to_agent_schema
          common_types = @specification.common_types_schema
          catalog_schema = catalog&.catalog_schema || PERMISSIVE_CATALOG
          documents = { "common_types.json" => common_types, "catalog.json" => catalog_schema }
          documents[common_types["$id"]] = common_types if common_types["$id"]

          [ schema["$id"], common_types["$id"] ].compact.each do |base|
            documents[URI.join(base, "common_types.json").to_s] ||= common_types
            documents[URI.join(base, "catalog.json").to_s] ||= catalog_schema
          end

          JSONSchemer.schema(
            schema.merge("$schema" => JSON_SCHEMA_DRAFT),
            ref_resolver: ->(uri) { documents[uri.to_s] || raise(CatalogError, "Cannot resolve #{uri}.") }
          )
        end
      end
    end
  end
end
