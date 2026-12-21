# frozen_string_literal: true

require "json"

module A2ui
  # Access to the A2UI protocol assets vendored under
  # data/specification. Instances are memoised per version because
  # the JSON documents are immutable and parsing them is not free.
  class Specification
    ROOT = File.expand_path("../../data/specification", __dir__)

    class << self
      # @param version [String, Symbol, Numeric] any accepted spelling of a
      #   supported version, e.g. "0.9.1", "v0.9.1" or :"1.0"
      # @return [Specification]
      def for(version)
        key = Constants.normalize_version(version)
        registry[key] ||= new(key)
      end

      private

      def registry
        @registry ||= {}
      end
    end

    attr_reader :version

    def initialize(version)
      @version = Constants.normalize_version(version)
      @config = Constants::SPECIFICATIONS.fetch(@version)
      @documents = {}
    end

    # The version string that appears in the `version` field of every
    # message: "v0.9.1" or "1.0".
    #
    # @return [String]
    def protocol_version
      @config.fetch(:protocol_version)
    end

    # Keys a dynamic value is recognised by. v1.0 prefixes them with "@" so
    # they cannot collide with a literal object's own keys.
    #
    # @return [String] "path" or "@path"
    def path_key = reserved("path")

    # @return [String] "call" or "@call"
    def call_key = reserved("call")

    # @return [String] "checks" or "@checks"
    def checks_key = reserved("checks")

    # The schema for a single agent-to-renderer message. Named
    # `server_to_client.json` in v0.9.1 and `agent_to_renderer.json` in v1.0.
    #
    # @return [Hash]
    def agent_to_renderer_schema
      document(@config.fetch(:agent_to_renderer))
    end

    # The schema for a single renderer-to-agent event.
    #
    # @return [Hash]
    def renderer_to_agent_schema
      document(@config.fetch(:renderer_to_agent))
    end

    # @return [Hash]
    def common_types_schema
      document(@config.fetch(:common_types))
    end

    # @param name [String] catalog directory name
    # @return [String] absolute path to the bundled catalog document
    def catalog_path(name = "basic")
      absolute_path("catalogs/#{name}/catalog.json")
    end

    # @param name [String] catalog directory name
    # @return [String] glob matching the bundled few-shot examples
    def examples_glob(name = "basic")
      absolute_path("catalogs/#{name}/examples/*.json")
    end

    # Extra authoring rules shipped alongside a catalog, if any. The Basic
    # Catalog uses these to spell out required properties the JSON Schema
    # alone does not communicate well to a model.
    #
    # @param name [String] catalog directory name
    # @return [String] the rules, or an empty string when the catalog has none
    def catalog_rules(name = "basic")
      path = absolute_path("catalogs/#{name}/rules.txt")
      File.exist?(path) ? File.read(path).strip : ""
    end

    # @param name [String] catalog directory name
    # @return [Boolean]
    def catalog?(name)
      File.exist?(catalog_path(name))
    end

    private

    def reserved(key)
      "#{@config.fetch(:reserved_prefix)}#{key}"
    end

    def document(relative_path)
      @documents[relative_path] ||= begin
        path = absolute_path(relative_path)
        unless File.exist?(path)
          raise CatalogError, "Missing bundled A2UI schema for v#{version}: #{path}"
        end

        JSON.parse(File.read(path)).freeze
      end
    end

    def absolute_path(relative_path)
      File.join(ROOT, @config.fetch(:directory), relative_path)
    end
  end
end
