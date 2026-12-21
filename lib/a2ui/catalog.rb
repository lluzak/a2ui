# frozen_string_literal: true

require "json"
require "set"

module A2ui
  # A component catalog paired with the protocol schemas it is used under.
  #
  # This is the unit the rest of the port works against: prompts are rendered
  # from it, payloads are validated against it, and restricting an agent to a
  # subset of components or message types produces a new, smaller catalog
  # rather than a flag checked later.
  class Catalog
    attr_reader :version, :name, :catalog_schema, :message_schema,
      :common_types_schema, :custom_cuttable_keys, :examples_glob,
      :fallback_instructions

    def initialize(version:, name:, catalog_schema:, message_schema:, common_types_schema:,
      custom_cuttable_keys: nil, examples_glob: nil, fallback_instructions: nil)
      @version = Constants.normalize_version(version)
      @name = name
      @catalog_schema = catalog_schema
      @message_schema = message_schema
      @common_types_schema = common_types_schema
      @custom_cuttable_keys = custom_cuttable_keys&.map(&:to_s)&.freeze
      @examples_glob = examples_glob
      @fallback_instructions = fallback_instructions
    end

    # The catalog's globally unique id, which every createSurface message
    # must carry so the renderer knows which component set to draw from.
    #
    # @return [String]
    def catalog_id
      id = catalog_schema[Constants::CATALOG_ID_KEY]
      raise CatalogError, "Catalog #{name.inspect} is missing #{Constants::CATALOG_ID_KEY}." unless id.is_a?(String)

      id
    end

    # @return [Array<String>] the component names this catalog defines
    def component_names
      components.keys
    end

    # @return [Hash] the component definitions, keyed by component name
    def components
      schema = catalog_schema[Constants::CATALOG_COMPONENTS_KEY]
      schema.is_a?(Hash) ? schema : {}
    end

    # Prose guidance for the model that the schema cannot express - which
    # components to reach for, how to format strings, which properties are
    # required in practice.
    #
    # v1.0 catalogs embed this as an `instructions` field; v0.9.1 shipped it
    # beside the catalog instead, which arrives here as a fallback.
    #
    # @return [String]
    def instructions
      embedded = catalog_schema["instructions"]
      return embedded.strip if embedded.is_a?(String) && !embedded.strip.empty?

      fallback_instructions.to_s.strip
    end

    # String keys whose partial values a stream parser may close off safely.
    #
    # @return [Array<String>]
    def cuttable_keys
      custom_cuttable_keys || Constants::DEFAULT_CUTTABLE_KEYS
    end

    # A copy of this catalog restricted to the given components, functions
    # and message types, with any now-unreferenced shared types dropped as
    # well.
    #
    # @param components [Array<String>, nil] component names to keep
    # @param messages [Array<String>, nil] message definition names to keep
    # @param functions [Array<String>, nil] function names to keep
    # @return [Catalog]
    def with_pruning(components: nil, messages: nil, functions: nil)
      pruned_catalog = SchemaPruner.prune_components(catalog_schema, components)
      pruned_catalog = SchemaPruner.prune_functions(pruned_catalog, functions)
      pruned_messages = SchemaPruner.prune_messages(message_schema, messages)
      pruned_common = SchemaPruner.prune_common_types(
        common_types_schema, [ pruned_catalog, pruned_messages ]
      )

      with(
        catalog_schema: pruned_catalog,
        message_schema: pruned_messages,
        common_types_schema: pruned_common
      )
    end

    # Merges extra component definitions on top of this catalog, which is how
    # a client's own inline catalog extends the one the agent ships with.
    #
    # @param component_definitions [Hash]
    # @param name [String]
    # @return [Catalog]
    def merge_components(component_definitions, name: Constants::INLINE_CATALOG_NAME)
      merged = SchemaPruner.deep_dup(catalog_schema)
      merged[Constants::CATALOG_COMPONENTS_KEY] =
        (merged[Constants::CATALOG_COMPONENTS_KEY] || {}).merge(component_definitions)

      with(name: name, catalog_schema: merged)
    end

    # Adds functions this catalog does not define, so a call into another
    # catalog validates inside one of this catalog's components.
    #
    # @param function_definitions [Hash]
    # @return [Catalog]
    def merge_functions(function_definitions)
      merged = SchemaPruner.deep_dup(catalog_schema)
      added = function_definitions.except(*(merged["functions"] || {}).keys)
      return self if added.empty?

      merged["functions"] = (merged["functions"] || {}).merge(added)
      refs = added.keys.map { |name| { "$ref" => "#/functions/#{name}" } }
      definitions = (merged["$defs"] ||= {})
      own = definitions.dig("anyFunction", "oneOf")
      definitions["anyFunction"] = { "oneOf" => (own.is_a?(Array) ? own : []) + refs }

      with(catalog_schema: merged)
    end

    # The schema block that goes into the system prompt. JSON is emitted
    # without whitespace: the model does not need it and every space costs a
    # token on every turn.
    #
    # @return [String]
    def render_as_llm_instructions
      blocks = [ Constants::SCHEMA_BLOCK_START ]
      blocks << "### Agent To Renderer Schema:\n#{JSON.generate(message_schema)}"

      if common_types_schema.is_a?(Hash) && common_types_schema["$defs"].is_a?(Hash) &&
          common_types_schema["$defs"].any?
        blocks << "### Common Types Schema:\n#{JSON.generate(common_types_schema)}"
      end

      blocks << "### Catalog Schema:\n#{JSON.generate(catalog_schema)}"
      blocks << Constants::SCHEMA_BLOCK_END

      blocks.join("\n\n")
    end

    # Few-shot examples for this catalog, concatenated into one prompt block.
    #
    # @param validate [Boolean] validate each example before including it, so
    #   a broken example fails at boot rather than teaching the model badly
    # @return [String] the examples block, or an empty string when there are none
    def load_examples(validate: false)
      paths = example_paths
      return "" if paths.empty?

      paths.map { |path| render_example(path, validate: validate) }.join("\n\n")
    end

    # @return [Validator]
    def validator
      @validator ||= Validator.new(self)
    end

    # @return [Specification]
    def specification
      @specification ||= Specification.for(version)
    end

    # @return [Array<String>] the example files that draw with this catalog
    def example_paths
      return [] if examples_glob.nil?

      Dir.glob(examples_glob).select { |path| File.file?(path) && !custom_components?(path) }.sort
    end

    private

    # Upstream ships examples that draw with components of a host's own;
    # they are not this catalog's, so they would teach a model names it lacks.
    def custom_components?(path)
      File.extname(path) == ".json" && File.read(path).include?('"customComponents"')
    end

    def render_example(path, validate:)
      content = File.read(path).strip
      label = File.basename(path, ".*")

      validate_example(path, content) if validate

      "---BEGIN #{label}---\n#{content}\n---END #{label}---"
    end

    def validate_example(path, content)
      payload = JSON.parse(content)
      payload = payload["messages"] if payload.is_a?(Hash) && payload.key?("messages")
      validator.validate!(payload)
    rescue JSON::ParserError, ValidationError => e
      raise CatalogError, "Example #{path} is not a valid A2UI payload: #{e.message}"
    end

    def with(**overrides)
      self.class.new(
        version: version,
        name: name,
        catalog_schema: catalog_schema,
        message_schema: message_schema,
        common_types_schema: common_types_schema,
        custom_cuttable_keys: custom_cuttable_keys,
        examples_glob: examples_glob,
        fallback_instructions: fallback_instructions,
        **overrides
      )
    end
  end
end
