# frozen_string_literal: true

require "json"

module A2ui
  # Strategies for getting a catalog document into memory.
  #
  # A catalog is the contract between agent and renderer: it names the
  # components the renderer knows how to draw and the shape of their
  # properties. Where that document comes from is deployment-specific, so it
  # sits behind a provider rather than being read inline.
  module CatalogProvider
    # @abstract Subclass and override {#load}.
    class Base
      # @return [Hash] the parsed catalog document
      def load
        raise NotImplementedError, "#{self.class.name} must implement #load"
      end
    end

    # Loads a catalog shipped with this gem for a given protocol version.
    class Bundled < Base
      attr_reader :version, :name

      def initialize(version:, name: "basic")
        super()
        @version = Constants.normalize_version(version)
        @name = name
      end

      def load
        specification = Specification.for(version)
        unless specification.catalog?(name)
          raise CatalogError, "No catalog named #{name.inspect} is bundled for A2UI v#{version}."
        end

        JSON.parse(File.read(specification.catalog_path(name)))
      end
    end

    # Loads a catalog from a JSON file on disk.
    class FileSystem < Base
      attr_reader :path

      def initialize(path)
        super()
        @path = path.to_s.delete_prefix("file://")
      end

      def load
        raise CatalogError, "Catalog file not found: #{path}" unless File.exist?(path)

        JSON.parse(File.read(path))
      rescue JSON::ParserError => e
        raise CatalogError, "Catalog file #{path} is not valid JSON: #{e.message}"
      end
    end

    # Wraps a catalog document that is already in memory - a client that sent
    # its own component definitions along with a request, for instance.
    class Inline < Base
      attr_reader :schema

      def initialize(schema)
        super()
        raise CatalogError, "Inline catalog must be a Hash, got #{schema.class}." unless schema.is_a?(Hash)

        @schema = schema
      end

      def load
        deep_dup(schema)
      end

      private

      def deep_dup(value)
        case value
        when Hash then value.transform_values { |nested| deep_dup(nested) }
        when Array then value.map { |nested| deep_dup(nested) }
        else value
        end
      end
    end
  end
end
