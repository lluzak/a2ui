# frozen_string_literal: true

module A2ui
  # Declares one catalog an agent is willing to render into, before the
  # catalog document itself has been loaded.
  class CatalogConfig
    attr_reader :name, :provider, :examples_glob, :custom_cuttable_keys, :instructions

    # @param name [String] a label for this catalog, used in error messages
    # @param provider [CatalogProvider::Base] how to load the document
    # @param examples_glob [String, nil] glob matching few-shot example files
    # @param custom_cuttable_keys [Array<String>, nil] overrides
    #   {Constants::DEFAULT_CUTTABLE_KEYS} for streaming
    # @param instructions [String, nil] prose guidance to use when the catalog
    #   document does not embed its own
    def initialize(name:, provider:, examples_glob: nil, custom_cuttable_keys: nil, instructions: nil)
      @name = name
      @provider = provider
      @examples_glob = examples_glob
      @custom_cuttable_keys = custom_cuttable_keys&.map(&:to_s)&.freeze
      @instructions = instructions
    end

    # Loads the catalog document and pairs it with the protocol schemas for
    # the given version.
    #
    # @param version [String] protocol version
    # @return [Catalog]
    def build(version:)
      specification = Specification.for(version)

      Catalog.new(
        version: version,
        name: name,
        catalog_schema: provider.load,
        message_schema: specification.agent_to_renderer_schema,
        common_types_schema: specification.common_types_schema,
        custom_cuttable_keys: custom_cuttable_keys,
        examples_glob: examples_glob,
        fallback_instructions: instructions
      )
    end

    # The Basic Catalog bundled with this gem, examples included.
    #
    # @param version [String] protocol version
    # @return [CatalogConfig]
    def self.bundled(version:, name: "basic", custom_cuttable_keys: nil)
      specification = Specification.for(version)

      new(
        name: name,
        provider: CatalogProvider::Bundled.new(version: version, name: name),
        examples_glob: specification.examples_glob(name),
        custom_cuttable_keys: custom_cuttable_keys,
        instructions: specification.catalog_rules(name)
      )
    end

    # A catalog document read from disk.
    #
    # @param path [String] path (or file:// URI) to the catalog JSON
    # @return [CatalogConfig]
    def self.from_path(name:, path:, examples_glob: nil, custom_cuttable_keys: nil, instructions: nil)
      new(
        name: name,
        provider: CatalogProvider::FileSystem.new(path),
        examples_glob: examples_glob,
        custom_cuttable_keys: custom_cuttable_keys,
        instructions: instructions
      )
    end

    # A catalog document that is already in memory.
    #
    # @param schema [Hash] the catalog document
    # @return [CatalogConfig]
    def self.from_schema(name:, schema:, examples_glob: nil, custom_cuttable_keys: nil, instructions: nil)
      new(
        name: name,
        provider: CatalogProvider::Inline.new(schema),
        examples_glob: examples_glob,
        custom_cuttable_keys: custom_cuttable_keys,
        instructions: instructions
      )
    end
  end
end
