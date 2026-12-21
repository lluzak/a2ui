# frozen_string_literal: true

module A2ui
  # The agent's A2UI configuration: which protocol version it speaks, which
  # catalogs it can render into, and whether it will accept components a
  # client defines itself.
  #
  # Everything downstream - prompts, parsing, validation - is reached through
  # here, so an application configures A2UI once and passes this object
  # around.
  class Format
    attr_reader :version, :catalogs, :accepts_inline_catalogs, :inference

    # @param version [String] protocol version, v1.0 by default
    # @param catalogs [Array<CatalogConfig>, nil] in preference order; the
    #   bundled Basic Catalog is used when none are given
    # @param accepts_inline_catalogs [Boolean] whether a client may extend the
    #   catalog with its own component definitions
    # @param inference [Symbol, #compile] the notation the model writes
    # @see InferenceFormats
    def initialize(version: Constants::DEFAULT_VERSION, catalogs: nil, accepts_inline_catalogs: false,
      inference: :json)
      @version = Constants.normalize_version(version)
      @inference = InferenceFormats.for(inference)
      @accepts_inline_catalogs = accepts_inline_catalogs
      configs = Array(catalogs).compact
      configs = [ CatalogConfig.bundled(version: @version) ] if configs.empty?
      @catalogs = configs.map { |config| config.build(version: @version) }
    end

    # @return [Catalog] the catalog used when the client expresses no preference
    def default_catalog
      catalogs.first
    end

    # @return [Array<String>] the catalog ids this agent can render into
    def catalog_ids
      catalogs.map(&:catalog_id)
    end

    # @return [String] the version string messages must carry, e.g. "1.0"
    def protocol_version
      Specification.for(version).protocol_version
    end

    # Picks the catalog to use for one exchange and trims it to what this
    # agent is allowed to emit.
    #
    # @param client_capabilities [Hash, nil] the client's A2UI capabilities,
    #   naming the catalogs it supports and any it defines inline
    # @param components [Array<String>, nil] restrict to these components
    # @param messages [Array<String>, nil] restrict to these message types
    # @param functions [Array<String>, nil] restrict to these functions
    # @return [Catalog]
    def catalog_for(client_capabilities: nil, components: nil, messages: nil, functions: nil)
      select_catalog(client_capabilities).with_pruning(components: components, messages: messages, functions: functions)
    end

    # Builds the system prompt for this agent.
    #
    # @param role [String] what this agent is for
    # @param catalogs [Array<Catalog>, nil] teach these together, for a reply
    #   that may draw on several; otherwise the one the client supports.
    #   They are taught as given: prune them yourself with Catalog#with_pruning
    # @return [String]
    # @see PromptGenerator#generate
    def prompt(role:, workflow: "", ui: "", client_capabilities: nil, components: nil, messages: nil,
      functions: nil, catalogs: nil, include_schema: true, include_examples: false, validate_examples: false)
      catalog = catalogs || catalog_for(
        client_capabilities: client_capabilities, components: components, messages: messages, functions: functions
      )

      PromptGenerator.new(catalog, inference: inference).generate(
        role: role,
        workflow: workflow,
        ui: ui,
        include_schema: include_schema,
        include_examples: include_examples,
        validate_examples: validate_examples
      )
    end

    # @param catalog [Catalog, Array<Catalog>] several for a reply that may
    #   draw on more than one
    # @return [Parser]
    def parser(catalog = default_catalog)
      Parser.new(catalog, inference: inference)
    end

    # @param catalog [Catalog, Array<Catalog>]
    # @return [StreamParser] a fresh parser; one instance tracks one stream
    def stream_parser(catalog = default_catalog, validate: true)
      inference.stream_parser(catalog, validate: validate)
    end

    # @param catalog [Catalog] validates function calls against this catalog
    # @return [ClientEvent::Parser] reads the events a renderer sends back
    def client_events(catalog = default_catalog)
      @client_events ||= {}
      @client_events[catalog.catalog_id] ||= ClientEvent::Parser.new(version: version, catalog: catalog)
    end

    private

    def select_catalog(client_capabilities)
      return default_catalog if client_capabilities.nil? || client_capabilities.empty?

      capabilities = stringify(client_capabilities)
      inline = Array(capabilities[Constants::INLINE_CATALOGS_KEY])
      supported_ids = Array(capabilities[Constants::SUPPORTED_CATALOG_IDS_KEY])

      if inline.any? && !accepts_inline_catalogs
        raise CatalogError,
          "The client sent inline catalog definitions, but this agent does not accept them. " \
          "Pass accepts_inline_catalogs: true to allow client-defined components."
      end

      base = mutually_supported(supported_ids) || default_catalog
      return base if inline.empty?

      inline.reduce(base) do |catalog, definition|
        catalog.merge_components(definition[Constants::CATALOG_COMPONENTS_KEY] || {})
      end
    end

    def mutually_supported(supported_ids)
      return nil if supported_ids.empty?

      by_id = catalogs.to_h { |catalog| [ catalog.catalog_id, catalog ] }
      match = supported_ids.find { |id| by_id.key?(id) }

      if match.nil?
        raise CatalogError,
          "No catalog in common with the client. The client supports #{supported_ids.join(', ')}; " \
          "this agent supports #{catalog_ids.join(', ')}."
      end

      by_id.fetch(match)
    end

    def stringify(capabilities)
      capabilities.to_h { |key, value| [ key.to_s, value ] }
    end
  end
end
