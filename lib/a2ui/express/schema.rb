# frozen_string_literal: true

module A2ui
  module Express
    # What the Express compiler reads from a catalog: each component's
    # properties in positional order, each function's parameters, and the
    # schema at any position. Ported from upstream's CatalogSchemaHelper.
    class Schema
      COMMON_REF = %r{(?:\A|/)common_types\.json#/(?:\$defs|definitions)/(\w+)\z}
      LOCAL_DEF = %r{\A#/(?:\$defs|definitions)/(\w+)\z}
      ENVELOPE = %w[catalogId metadata accessibility checks].freeze
      AT_ENVELOPE = %w[@catalogId @metadata @accessibility @checks].freeze
      COMBINATORS = %w[allOf oneOf anyOf].freeze
      TYPE_KEYS = %w[type const enum $ref allOf oneOf anyOf properties items prefixItems not].freeze
      STANDARD_CATALOG_ID = "The catalog ID for this component, overriding any surface-level default catalogId."

      Component = Struct.new(:properties, :required, :checkable, :custom_envelope, :enums)

      attr_reader :catalog, :catalog_id, :components, :functions, :system_functions

      # @param catalogs [Catalog, Array<Catalog>]
      # @return [Hash{String => Schema}] by catalog id, in catalog order
      # @raise [CatalogError] when Express cannot work across them
      def self.all(catalogs)
        catalogs = catalogs.is_a?(Array) ? catalogs : [ catalogs ]
        raise CatalogError, "Express needs at least one catalog." if catalogs.empty?

        ids = catalogs.map(&:catalog_id)
        raise CatalogError, "Several catalogs share the id #{ids.detect { |id| ids.count(id) > 1 }.inspect}." if ids.uniq != ids

        versions = catalogs.map(&:version).uniq
        raise CatalogError, "The catalogs target different A2UI versions: #{versions.join(', ')}." if versions.size > 1
        if catalogs.size > 1 && versions.first != Constants::VERSION_1_0
          raise CatalogError, "Several catalogs need A2UI v1.0 or later, but the target version is #{versions.first}."
        end

        catalogs.to_h { |catalog| [ catalog.catalog_id, new(catalog) ] }
      end

      # @param catalog [Catalog]
      def initialize(catalog)
        @catalog = catalog
        @catalog_id = catalog.catalog_id
        @document = catalog.catalog_schema
        @common_defs = catalog.common_types_schema.is_a?(Hash) ? catalog.common_types_schema["$defs"] || {} : {}
        @components = (@document["components"] || {}).transform_values { |s| inline(s) }
        @functions = (@document["functions"] || {}).transform_values { |s| inline(s) }
        @system_functions = @common_defs.values.filter_map do |s|
          name = s.is_a?(Hash) && s["properties"].is_a?(Hash) && s["properties"].dig("@call", "const")
          [ name, s ] if name.is_a?(String) && name.start_with?("@")
        end.to_h
        @shapes = {}
      end

      # @return [String, nil] the common type a `$ref` names
      def self.common_def_name(ref)
        return unless ref.is_a?(String)

        ref[COMMON_REF, 1] || ref[LOCAL_DEF, 1]
      end

      def self.subschemas(schema)
        COMBINATORS.flat_map { |key| schema[key].is_a?(Array) ? schema[key] : [] }
      end

      # Whether the schema at a position takes an Action, directly or through
      # a combinator.
      def self.action_slot?(schema, seen = Set.new)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return true if common_def_name(schema["$ref"]) == "Action" || flattened_action?(schema)

        subschemas(schema).any? { |sub| action_slot?(sub, seen) }
      end

      def self.flattened_action?(schema)
        return false unless [ nil, "object" ].include?(schema["type"])

        props = schema["properties"]
        return false unless props.is_a?(Hash) && schema["required"].is_a?(Array)
        return false unless [ [ "event" ], [ "functionCall" ] ].include?(props.keys)

        key = props.keys.first
        sub = props[key]
        schema["required"].include?(key) && sub.is_a?(Hash) &&
          (sub.key?("$ref") || sub["type"] == "object" || sub["properties"].is_a?(Hash) || COMBINATORS.any? { |k| sub.key?(k) })
      end

      def specification
        catalog.specification
      end

      def v1?
        catalog.version == Constants::VERSION_1_0
      end

      def component(name)
        @shapes[name] ||= crawl(name)
      end

      def property_schema(component_name, property)
        schema = components[component_name]
        return unless schema.is_a?(Hash)

        own = schema["properties"]
        return (own[property].is_a?(Hash) ? own[property] : nil) if own.is_a?(Hash) && own.key?(property)

        sub = ordered_subschemas(schema).find { |s| s["properties"].is_a?(Hash) && s["properties"].key?(property) }
        sub && (sub["properties"][property].is_a?(Hash) ? sub["properties"][property] : nil)
      end

      # @return [String, nil] "Child", "ChildList" or "Action"
      def property_type(component_name, property)
        crawl_ref(property_schema(component_name, property), Set.new)
      end

      def function_parameters(name)
        function_signature(function_schema(name)).first
      end

      def function_required(name)
        function_signature(function_schema(name)).last
      end

      def function_parameter_schema(name, parameter)
        args_schemas(function_schema(name)).each do |args|
          found = args["properties"][parameter] if args["properties"].is_a?(Hash)
          return found.is_a?(Hash) ? found : nil if found
        end
        nil
      end

      def accepts_number?(schema, seen = Set.new, in_common: false)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)

        type = schema["type"]
        return true if %w[number integer].include?(type) || (type.is_a?(Array) && type.intersect?(%w[number integer]))
        return true if number?(schema["const"])
        return true if schema["enum"].is_a?(Array) && schema["enum"].any? { |v| number?(v) }

        if (ref = schema["$ref"]).is_a?(String)
          resolved, common = deref(ref, in_common)
          return true if resolved == :unknown || (resolved && accepts_number?(resolved, seen, in_common: common))
        end
        return true if Schema.subschemas(schema).any? { |sub| accepts_number?(sub, seen, in_common: in_common) }

        TYPE_KEYS.none? { |key| schema.key?(key) }
      end

      # The schema of an array's items, following refs and combinators.
      def item_schema(schema)
        resolve_at(schema, nil, Set.new, false)
      end

      # The schema of an object's property, falling back to additionalProperties.
      def property_schema_in(schema, name)
        additional = []
        resolve_at(schema, name, Set.new, false, additional) || additional.first
      end

      private

      def number?(value)
        value.is_a?(Numeric)
      end

      def crawl(name)
        props = {}
        required = []
        checkable = false
        ordered_subschemas(components[name]).each do |sub|
          checkable = true if sub["$ref"].is_a?(String) && sub["$ref"].include?("Checkable")
          sub["properties"].each { |key, value| props[key] = value unless props.key?(key) } if sub["properties"].is_a?(Hash)
          required |= sub["required"] if sub["required"].is_a?(Array)
        end
        checkable = true if props.key?("@checks") || standard_checks?(props["checks"])

        custom = ENVELOPE & props.keys
        custom.delete("checks") if standard_checks?(props["checks"])
        custom.delete("catalogId") if props["catalogId"].is_a?(Hash) && props["catalogId"]["description"] == STANDARD_CATALOG_ID
        custom.delete("metadata") if closed_metadata?(props["metadata"])
        custom.delete("accessibility") if standard_accessibility?(props["accessibility"])

        excluded = [ "component", "id", *AT_ENVELOPE, *(%w[catalogId metadata accessibility] - custom) ]
        excluded << "checks" if checkable && !custom.include?("checks")
        ordered = props.keys - excluded
        enums = ordered.filter_map { |key| (enum = find_enum(property_schema(name, key), Set.new)) && [ key, enum ] }.to_h
        ordered << "checks" if checkable && !custom.include?("checks")

        Component.new(ordered, required, checkable, custom, enums)
      end

      # The component's own definition first, then its allOf mixins, in
      # pre-order, so positions stay the same across protocol versions.
      def ordered_subschemas(schema)
        specific = []
        common = []
        visit = lambda do |node, root|
          return unless node.is_a?(Hash)

          props = node["properties"]
          if props.is_a?(Hash) && props.key?("component")
            specific << node
          elsif !root || props.is_a?(Hash) || node.key?("required") || node.key?("$ref")
            common << node
          end
          node["allOf"].each { |sub| visit.call(sub, false) } if node["allOf"].is_a?(Array)
        end
        visit.call(schema, true)
        specific + common
      end

      def standard_checks?(schema)
        return false unless schema.is_a?(Hash)
        return true if schema["$ref"].is_a?(String) && schema["$ref"].end_with?("/Checkable")

        items = schema["items"]
        items.is_a?(Hash) && items["$ref"].is_a?(String) && items["$ref"].end_with?("/CheckRule")
      end

      def closed_metadata?(schema)
        schema.is_a?(Hash) && schema["properties"].is_a?(Hash) && schema["properties"].keys == [ "extensions" ] &&
          schema["additionalProperties"] == false
      end

      def standard_accessibility?(schema)
        return false unless schema.is_a?(Hash)
        return true if schema["$ref"].to_s.end_with?("/AccessibilityAttributes")

        schema["properties"].is_a?(Hash) && (%w[label description] - schema["properties"].keys).empty? &&
          schema["additionalProperties"] == false
      end

      def find_enum(schema, seen)
        return unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return schema["enum"] if schema["enum"].is_a?(Array)

        Schema.subschemas(schema).each do |sub|
          found = find_enum(sub, seen)
          return found if found
        end
        nil
      end

      def crawl_ref(schema, seen)
        return unless schema.is_a?(Hash) && seen.add?(schema.object_id)

        ref = schema["$ref"]
        if ref.is_a?(String)
          return "ChildList" if ref.include?("ChildList")
          return "Child" if ref.include?("Child") || ref.include?("ComponentId")
          return "Action" if ref.include?("Action")
        end
        return "Action" if Schema.flattened_action?(schema)

        Schema.subschemas(schema).each do |sub|
          found = crawl_ref(sub, seen)
          return found if found
        end
        nil
      end

      def function_schema(name)
        functions[name] || system_functions[name]
      end

      def args_schemas(schema)
        return [] unless schema.is_a?(Hash)

        [ schema, *(schema["allOf"].is_a?(Array) ? schema["allOf"] : []) ].filter_map do |sub|
          args = sub.is_a?(Hash) && sub["properties"].is_a?(Hash) && sub["properties"]["args"]
          args if args.is_a?(Hash)
        end
      end

      def function_signature(schema)
        args = args_schemas(schema)
        [ args.flat_map { |a| a["properties"].is_a?(Hash) ? a["properties"].keys : [] }.uniq,
          args.flat_map { |a| a["required"].is_a?(Array) ? a["required"] : [] } ]
      end

      # `additionalProperties` covers only what nothing declares, so it is
      # collected and waits until `$ref` and the combinators are searched.
      def resolve_at(schema, property, seen, in_common, additional = [])
        return unless schema.is_a?(Hash) && seen.add?(schema.object_id)

        if property.nil?
          return schema["items"] if schema["items"].is_a?(Hash)
        else
          declared = schema["properties"][property] if schema["properties"].is_a?(Hash)
          return declared if declared.is_a?(Hash)
          additional << schema["additionalProperties"] if schema["additionalProperties"].is_a?(Hash)
        end

        if (ref = schema["$ref"]).is_a?(String)
          resolved, common = deref(ref, in_common)
          found = resolve_at(resolved, property, seen, common, additional) if resolved.is_a?(Hash)
          return found if found
        end

        Schema.subschemas(schema).each do |sub|
          found = resolve_at(sub, property, seen, in_common, additional)
          return found if found
        end
        nil
      end

      # @return [Array(Hash, Boolean)] the schema a ref names and whether it
      #   lives in the common types; :unknown for a ref we cannot follow
      def deref(ref, in_common)
        if (name = ref[COMMON_REF, 1])
          [ @common_defs[name] || :unknown, true ]
        elsif in_common && (name = ref[LOCAL_DEF, 1])
          [ @common_defs[name] || :unknown, true ]
        elsif ref.start_with?("#/") || ref.start_with?("catalog.json#/")
          [ pointer(ref.delete_prefix("catalog.json")) || :unknown, false ]
        else
          [ :unknown, false ]
        end
      end

      def pointer(ref)
        ref.delete_prefix("#/").split("/").reduce(@document) do |node, part|
          node.is_a?(Hash) ? node[part.gsub("~1", "/").gsub("~0", "~")] : nil
        end
      end

      # Replaces the catalog's own `#/...` refs with what they name, so a mixin
      # in `$defs` reads like an inline allOf. Refs to common type names stay.
      def inline(node, stack = [])
        case node
        when Array then node.map { |item| inline(item, stack) }
        when Hash
          ref = node["$ref"]
          if ref.is_a?(String) && ref.start_with?("#/") && !@common_defs.key?(ref[LOCAL_DEF, 1]) && !stack.include?(ref)
            target = pointer(ref)
            return inline(target, stack + [ ref ]).merge(inline(node.except("$ref"), stack)) if target.is_a?(Hash)
          end
          node.transform_values { |value| inline(value, stack) }
        else node
        end
      end
    end
  end
end
