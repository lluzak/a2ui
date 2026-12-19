# frozen_string_literal: true

require "json"
require "json_schemer"
require "uri"

module A2ui
  # Validates agent-to-renderer payloads against a catalog.
  #
  # Three layers, cheapest first: each message against its own schema branch,
  # then the component graph, then nesting depth and data paths. Branches are
  # checked one at a time rather than through the top-level `oneOf`, which
  # keeps the error specific to the message the agent actually sent.
  class Validator
    JSON_SCHEMA_DRAFT = "https://json-schema.org/draft/2020-12/schema"

    # Locates the component branch a schema error came from, and the component
    # instance a data pointer sits inside.
    COMPONENT_BRANCH = %r{/components/([^/]+)}
    COMPONENT_POINTER = %r{\A(/[^/]+/components/\d+)}

    attr_reader :catalog

    def initialize(catalog)
      @catalog = catalog
      @schemers = {}
    end

    # @param payload [Array<Hash>, Hash] one message or a list of them
    # @param allow_dangling_references [Boolean]
    # @param allow_missing_root [Boolean]
    # @raise [ValidationError] with every schema problem found, or the first
    #   structural one
    # @return [Array<Hash>] the payload, normalised to a list of messages
    def validate!(payload, allow_dangling_references: false, allow_missing_root: false)
      messages = normalize(payload)
      CallChecker.new([ catalog ]).check!(messages)

      details = schema_errors(messages)
      if details.any?
        raise ValidationError.new("A2UI validation failed: #{details.first.message}", details: details)
      end

      check_integrity!(
        messages,
        allow_dangling_references: allow_dangling_references,
        allow_missing_root: allow_missing_root
      )

      messages
    end

    # The same checks, reported instead of raised.
    #
    # @return [Array<ErrorDetail>] empty when the payload is valid
    def validate(payload, allow_dangling_references: false, allow_missing_root: false)
      validate!(
        payload,
        allow_dangling_references: allow_dangling_references,
        allow_missing_root: allow_missing_root
      )
      []
    rescue ValidationError => e
      e.details.any? ? e.details : [ ErrorDetail.new("root", "invalid_value", e.message) ]
    end

    # @return [Boolean]
    def valid?(payload, **options)
      validate(payload, **options).empty?
    end

    # @param call [Hash] a function call, as it is written in a payload
    # @return [Array<String>] where it departs from its function's schema;
    #   empty when it matches, or when the catalog has no such function
    def call_errors(call)
      name = call[catalog.specification.call_key]
      return [] unless (catalog.catalog_schema["functions"] || {}).key?(name)

      schemer = @schemers["function #{name}"] ||= JSONSchemer.schema(
        { "$schema" => JSON_SCHEMA_DRAFT, "$ref" => "#{URI.join(message_schema_id, 'catalog.json')}#/functions/#{name}" },
        ref_resolver: ref_resolver
      )
      schemer.validate(call).map { |error| error["error"] }
    end

    # Maps each message key ("createSurface") to the schema definition that
    # describes it ("CreateSurfaceMessage").
    #
    # @return [Hash{String => String}]
    def message_definitions
      @message_definitions ||= begin
        definitions = catalog.message_schema["$defs"] || {}

        definitions.each_with_object({}) do |(definition_name, definition), map|
          required = definition["required"]
          next unless required.is_a?(Array)

          key = (required - [ "version" ]).first
          map[key] = definition_name if key
        end
      end
    end

    private

    def normalize(payload)
      case payload
      when Array then payload
      when Hash then [ payload ]
      else
        raise ValidationError.new(
          "A2UI payload must be a message or a list of messages, got #{payload.class}.",
          details: [ ErrorDetail.new("root", "type_mismatch", "Expected an object or array.") ]
        )
      end
    end

    def schema_errors(messages)
      messages.each_with_index.flat_map { |message, index| message_errors(message, index) }
    end

    def message_errors(message, index)
      unless message.is_a?(Hash)
        return [ ErrorDetail.new("#{index}", "type_mismatch", "Message must be an object.") ]
      end

      definition_name = message_definitions[message_key(message)]
      return [ unknown_message_error(message, index) ] if definition_name.nil?

      errors = schemer_for(definition_name).validate(message).to_a
      return [] if errors.empty?

      relevant = relevant_errors(errors, message)
      relevant.map { |error| to_detail(error, index) }
    end

    # Components are validated through a union of every component the catalog
    # defines, so one wrong property produces a failure from every branch. The
    # branch that matters is the one for the component's own type; the rest
    # are noise, and reporting a Button's mistake as "value is not: Text" sends
    # a model off fixing the wrong thing.
    def relevant_errors(errors, message)
      matching = errors.reject { |error| wrong_component_branch?(error, message) }
      return matching if matching.any?

      unknown = unknown_component_error(errors, message)
      unknown ? [ unknown ] : errors
    end

    def wrong_component_branch?(error, message)
      branch = error["schema_pointer"].to_s[COMPONENT_BRANCH, 1]
      return false if branch.nil?

      component = component_at(message, error["data_pointer"].to_s)
      return false unless component.is_a?(Hash)

      component["component"].is_a?(String) && component["component"] != branch
    end

    # Every branch mismatching means the component names a type this catalog
    # does not have - which is the one thing worth saying.
    def unknown_component_error(errors, message)
      pointer = errors.filter_map { |error| error["data_pointer"].to_s[COMPONENT_POINTER, 1] }.first
      return nil if pointer.nil?

      component = component_at(message, pointer)
      type = component.is_a?(Hash) ? component["component"] : nil
      return nil unless type.is_a?(String)

      available = catalog.component_names.sort.join(", ")
      {
        "data_pointer" => pointer,
        "type" => "enum",
        "error" => "Unknown component #{type.inspect}. This catalog defines: #{available}."
      }
    end

    def component_at(message, data_pointer)
      pointer = data_pointer[COMPONENT_POINTER, 1]
      return nil if pointer.nil?

      pointer.delete_prefix("/").split("/").reduce(message) do |node, segment|
        case node
        when Hash then node[segment]
        when Array then node[segment.to_i]
        end
      end
    end

    def message_key(message)
      (message.keys - [ "version" ]).first
    end

    def unknown_message_error(message, index)
      key = message_key(message)
      permitted = message_definitions.keys.sort.join(", ")

      if key.nil?
        ErrorDetail.new("#{index}", "missing_field", "Message is empty; expected one of: #{permitted}.")
      else
        ErrorDetail.new(
          "#{index}.#{key}",
          "invalid_value",
          "Unknown or disallowed message type #{key.inspect}; expected one of: #{permitted}."
        )
      end
    end

    def to_detail(error, index)
      pointer = error["data_pointer"].to_s
      path = pointer.empty? ? index.to_s : "#{index}#{pointer.tr('/', '.')}"

      ErrorDetail.new(path, error_code(error), error["error"] || error["type"])
    end

    def error_code(error)
      case error["type"]
      when "required" then "missing_field"
      when "additionalProperties", "unevaluatedProperties" then "extra_field"
      when "object", "array", "string", "integer", "number", "boolean", "null" then "type_mismatch"
      else "invalid_value"
      end
    end

    def check_integrity!(messages, allow_dangling_references:, allow_missing_root:)
      component_groups = messages.map { |message| components_in(message) }.reject(&:empty?)

      if component_groups.any?
        IntegrityChecker.check_components!(
          component_groups,
          reference_fields,
          allow_dangling_references: allow_dangling_references,
          allow_missing_root: allow_missing_root
        )
      end

      IntegrityChecker.check_recursion_and_paths!(messages)
    end

    def components_in(message)
      return [] unless message.is_a?(Hash)

      Constants::COMPONENT_CARRYING_KEYS.flat_map do |key|
        body = message[key]
        components = body.is_a?(Hash) ? body["components"] : nil
        components.is_a?(Array) ? components.select { |component| component.is_a?(Hash) } : []
      end
    end

    def reference_fields
      @reference_fields ||= ComponentReferences.extract_fields(catalog)
    end

    def schemer_for(definition_name)
      @schemers[definition_name] ||= JSONSchemer.schema(
        {
          "$schema" => JSON_SCHEMA_DRAFT,
          "$ref" => "#{message_schema_id}#/$defs/#{definition_name}"
        },
        ref_resolver: ref_resolver
      )
    end

    def message_schema_id
      @message_schema_id ||= catalog.message_schema.fetch("$id") do
        raise CatalogError, "The A2UI message schema for v#{catalog.version} has no $id."
      end
    end

    # Resolves the handful of cross-document `$ref`s the specification uses.
    # Everything is already in memory, so nothing is ever fetched over the
    # network - an unresolvable reference is a configuration bug and says so.
    def ref_resolver
      documents = resolvable_documents

      lambda do |uri|
        documents[uri.to_s] || raise(
          CatalogError,
          "Cannot resolve schema reference #{uri}. Known schemas: #{documents.keys.sort.join(', ')}."
        )
      end
    end

    def resolvable_documents
      @resolvable_documents ||= begin
        message_schema = link_components(catalog.message_schema)
        common_types = link_functions(catalog.common_types_schema)
        catalog_schema = catalog.catalog_schema

        documents = {}
        register(documents, message_schema["$id"], message_schema)
        register(documents, common_types["$id"], common_types)
        register(documents, catalog_schema["$id"], catalog_schema)

        # The message schema refers to its catalog and shared types as
        # siblings, and the catalog does the same in reverse.
        [ message_schema["$id"], catalog_schema["$id"], common_types["$id"] ].compact.each do |base|
          register(documents, URI.join(base, "catalog.json").to_s, catalog_schema)
          register(documents, URI.join(base, "common_types.json").to_s, common_types)
        end

        documents
      end
    end

    # v1.0 leaves checking a component against its catalog to whoever holds
    # the catalog: the message schema only asks for an id and a name. The
    # catalog's union goes back into a copy, so one schema says everything.
    def link_components(message_schema)
      parts = message_schema.dig("$defs", "Component", "allOf")
      return message_schema unless parts.is_a?(Array) && unlinked?(parts, "anyComponent")

      component = message_schema["$defs"]["Component"].merge(
        "allOf" => parts + [ { "$ref" => "catalog.json#/$defs/anyComponent" } ], "unevaluatedProperties" => false
      )
      message_schema.merge("$defs" => message_schema["$defs"].merge("Component" => component))
    end

    # The same for a call: the common types take any name and arguments.
    def link_functions(common_types)
      parts = common_types.dig("$defs", "FunctionCall", "allOf")
      return common_types unless parts.is_a?(Array) && unlinked?(parts, "anyFunction")

      system = parts.flat_map { |part| part["oneOf"] || [] }.select { |branch| branch.key?("$ref") }
      call = common_types["$defs"]["FunctionCall"].merge(
        "allOf" => parts.reject { |part| part.key?("oneOf") } +
          [ { "oneOf" => [ { "$ref" => "catalog.json#/$defs/anyFunction" } ] + system } ],
        "unevaluatedProperties" => false
      )
      common_types.merge("$defs" => common_types["$defs"].merge("FunctionCall" => call))
    end

    def unlinked?(parts, union)
      catalog.catalog_schema.dig("$defs", union) && !JSON.generate(parts).include?("catalog.json#/$defs/#{union}")
    end

    def register(documents, uri, document)
      return if uri.nil? || documents.key?(uri)

      documents[uri] = document
    end
  end
end
