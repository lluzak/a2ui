# frozen_string_literal: true

require "set"

module A2ui
  # Works out, from the catalog schema, how each property of a component
  # behaves.
  #
  # Nothing can treat every property the same way. `text` may be bound to the
  # data model; `children` names other components; `action` describes what
  # happens when the user does something; `checks` is a list of validation
  # rules. The catalog says which is which, in the types a property's schema
  # bottoms out in - so this follows the `$ref` chain and reports what it
  # found, rather than hard-coding property names per component.
  module PropertyBehavior
    # How a property is handled once its type is known.
    #
    # :dynamic     — resolvable against the data model
    # :action      — a user interaction to report back to the agent
    # :child       — the id of one other component
    # :child_list  — several component ids, or a template over a list
    # :checkable   — validation rules to evaluate
    # :array       — a list, each element handled by `element`
    # :object      — a structure, each key handled by `shape`
    # :static      — used as it is
    Behavior = Struct.new(:kind, :shape, :element, keyword_init: true) do
      def dynamic? = kind == :dynamic
      def action? = kind == :action
      def child? = kind == :child
      def child_list? = kind == :child_list
      def checkable? = kind == :checkable
      def structural? = child? || child_list?
    end

    ACTION_TYPES = %w[Action].freeze
    CHILD_TYPES = %w[ComponentId Child].freeze
    CHILD_LIST_TYPES = %w[ChildList].freeze
    DYNAMIC_TYPES = %w[
      DataBinding DynamicValue DynamicString DynamicNumber DynamicBoolean DynamicStringList
    ].freeze

    # Part of the component envelope, not of a component's own API.
    ENVELOPE_PROPERTIES = %w[id component].freeze

    MAX_DEPTH = 10

    STATIC = Behavior.new(kind: :static).freeze

    module_function

    # @param catalog [Catalog]
    # @param type [String] a component name
    # @return [Hash{String => Behavior}] behaviour per property, empty when the
    #   catalog has no such component
    def for_component(catalog, type)
      schema = catalog.components[type]
      return {} if schema.nil?

      Walker.new(catalog).properties_of(schema)
    end

    # Every component's property behaviour, walked once per catalog.
    #
    # @param catalog [Catalog]
    # @return [Hash{String => Hash{String => Behavior}}]
    def for_catalog(catalog)
      walker = Walker.new(catalog)

      catalog.components.transform_values { |schema| walker.properties_of(schema) }
    end

    # Follows a catalog's `$ref` chains and classifies what it finds.
    class Walker
      # The property that carries validation rules is named rather than typed
      # in the schema, so it is matched by name here too.
      def initialize(catalog)
        @checks_key = Specification.for(catalog.version).checks_key
        @catalog_schema = catalog.catalog_schema
        @common_types = catalog.common_types_schema
      end

      # @param component_schema [Hash]
      # @return [Hash{String => Behavior}]
      def properties_of(component_schema)
        collect(component_schema, component_schema, {})
      end

      private

      attr_reader :catalog_schema, :common_types

      def collect(schema, component_schema, behaviors)
        return behaviors unless schema.is_a?(Hash)

        schema["properties"]&.each do |name, property_schema|
          next if ENVELOPE_PROPERTIES.include?(name)

          behaviors[name] = behavior_for(name, property_schema, component_schema)
        end

        %w[allOf oneOf anyOf].each do |combinator|
          Array(schema[combinator]).each do |branch|
            collect(resolve(branch, component_schema) || branch, component_schema, behaviors)
          end
        end

        behaviors
      end

      def behavior_for(name, schema, component_schema, depth = 0)
        return STATIC if depth > MAX_DEPTH
        return Behavior.new(kind: :checkable) if name == @checks_key

        kind = named_kind(schema, component_schema)
        return Behavior.new(kind: kind) if kind

        resolved = resolve_chain(schema, component_schema)
        return STATIC unless resolved.is_a?(Hash)

        structure_for(resolved, component_schema, depth)
      end

      def structure_for(schema, component_schema, depth)
        if schema["type"] == "array" && schema["items"]
          element = behavior_for(nil, schema["items"], component_schema, depth + 1)
          return Behavior.new(kind: :array, element: element)
        end

        if schema["properties"].is_a?(Hash)
          shape = schema["properties"].to_h do |name, property_schema|
            [ name, behavior_for(name, property_schema, component_schema, depth + 1) ]
          end

          return Behavior.new(kind: :object, shape: shape)
        end

        STATIC
      end

      # Looks for one of the protocol's named types anywhere in a property's
      # `$ref` chain or its union branches.
      def named_kind(schema, component_schema, seen = Set.new)
        return nil unless schema.is_a?(Hash)

        reference = schema["$ref"]
        if reference.is_a?(String)
          kind = kind_for_type(reference.split("/").last)
          return kind if kind

          if seen.add?(reference)
            kind = named_kind(resolve(schema, component_schema), component_schema, seen)
            return kind if kind
          end
        end

        %w[oneOf anyOf allOf].each do |combinator|
          Array(schema[combinator]).each do |branch|
            kind = named_kind(branch, component_schema, seen)
            return kind if kind
          end
        end

        nil
      end

      def kind_for_type(name)
        return :action if ACTION_TYPES.include?(name)
        return :child if CHILD_TYPES.include?(name)
        return :child_list if CHILD_LIST_TYPES.include?(name)
        return :dynamic if DYNAMIC_TYPES.include?(name)

        nil
      end

      def resolve_chain(schema, component_schema, seen = Set.new)
        current = schema

        while current.is_a?(Hash) && current["$ref"].is_a?(String) && seen.add?(current["$ref"])
          resolved = resolve(current, component_schema)
          break if resolved.nil?

          current = resolved
        end

        current
      end

      def resolve(schema, component_schema)
        return nil unless schema.is_a?(Hash)

        reference = schema["$ref"]
        return nil unless reference.is_a?(String)

        if reference.start_with?("#/")
          dig(component_schema, reference) || dig(catalog_schema, reference)
        elsif reference.include?("common_types.json#/")
          dig(common_types, "##{reference.split('#').last}")
        end
      end

      def dig(document, pointer)
        segments = pointer.delete_prefix("#/").split("/")
        return nil if segments.empty?

        node = segments.reduce(document) do |current, segment|
          return nil unless current.is_a?(Hash)

          current[segment.gsub("~1", "/").gsub("~0", "~")]
        end

        node.is_a?(Hash) ? node : nil
      end
    end
  end
end
