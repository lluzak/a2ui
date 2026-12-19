# frozen_string_literal: true

module A2ui
  # Trims JSON Schema documents down to what a given agent is allowed to
  # emit.
  #
  # Schemas go into the system prompt verbatim, so they are the single
  # largest thing an A2UI agent pays for on every turn. Restricting an agent
  # to five components should shrink the prompt to five components' worth of
  # schema, not just make the other thirteen invalid.
  module SchemaPruner
    module_function

    # Restricts a catalog to the named components, in both the `components`
    # map and the `anyComponent` union that messages reference.
    #
    # @param catalog_schema [Hash]
    # @param allowed [Array<String>]
    # @return [Hash] a pruned copy
    def prune_components(catalog_schema, allowed)
      prune_members(catalog_schema, allowed, Constants::CATALOG_COMPONENTS_KEY, "anyComponent", "component")
    end

    # Restricts a catalog to the named functions, in both the `functions`
    # map and the `anyFunction` union.
    #
    # @param catalog_schema [Hash]
    # @param allowed [Array<String>]
    # @return [Hash] a pruned copy
    def prune_functions(catalog_schema, allowed)
      prune_members(catalog_schema, allowed, "functions", "anyFunction", "function")
    end

    # @api private
    def prune_members(catalog_schema, allowed, section, union, label)
      return catalog_schema if allowed.nil? || allowed.empty?

      allowed = allowed.map(&:to_s)
      pruned = deep_dup(catalog_schema)

      members = pruned[section]
      if members.is_a?(Hash)
        unknown = allowed - members.keys
        if unknown.any?
          raise CatalogError,
            "Unknown #{label}(s) #{unknown.join(', ')}. " \
            "This catalog defines: #{members.keys.sort.join(', ')}."
        end

        pruned[section] = members.slice(*allowed)
      end

      any = pruned.dig("$defs", union)
      if any.is_a?(Hash) && any["oneOf"].is_a?(Array)
        any["oneOf"] = any["oneOf"].select do |branch|
          ref = branch.is_a?(Hash) ? branch["$ref"] : nil
          ref.is_a?(String) && allowed.include?(ref.split("/").last)
        end
      end

      pruned
    end

    # Restricts the agent-to-renderer schema to the named message types
    # (`CreateSurfaceMessage`, `UpdateComponentsMessage`, ...), dropping any
    # definition no longer reachable from them.
    #
    # @param message_schema [Hash]
    # @param allowed [Array<String>]
    # @return [Hash] a pruned copy
    def prune_messages(message_schema, allowed)
      return message_schema if allowed.nil? || allowed.empty?

      allowed = allowed.map(&:to_s)
      pruned = deep_dup(message_schema)

      if pruned["oneOf"].is_a?(Array)
        pruned["oneOf"] = pruned["oneOf"].select do |branch|
          ref = branch.is_a?(Hash) ? branch["$ref"] : nil
          ref.is_a?(String) && ref.start_with?("#/$defs/") && allowed.include?(ref.split("/").last)
        end

        if pruned["oneOf"].empty?
          raise CatalogError,
            "None of the allowed messages #{allowed.join(', ')} exist in the " \
            "agent-to-renderer message schema."
        end
      end

      if pruned["$defs"].is_a?(Hash)
        pruned["$defs"] = reachable_definitions(pruned["$defs"], allowed)
      end

      pruned
    end

    # Drops shared type definitions that nothing left in the catalog or
    # message schema still points at.
    #
    # @param common_types_schema [Hash]
    # @param referencing_schemas [Array<Hash>] the schemas whose $refs matter
    # @return [Hash] a pruned copy
    def prune_common_types(common_types_schema, referencing_schemas)
      definitions = common_types_schema["$defs"]
      return common_types_schema unless definitions.is_a?(Hash)

      roots = referencing_schemas.flat_map { |schema| collect_refs(schema).to_a }
        .select { |ref| ref.include?("common_types.json#/$defs/") }
        .map { |ref| ref.split("#/$defs/").last }
        .uniq

      pruned = deep_dup(common_types_schema)
      pruned["$defs"] = reachable_definitions(pruned["$defs"], roots)
      pruned
    end

    # Walks `#/$defs/...` references breadth-first from the given roots and
    # keeps only the definitions that are reachable.
    #
    # @param definitions [Hash]
    # @param roots [Array<String>]
    # @param ref_prefix [String]
    # @return [Hash]
    def reachable_definitions(definitions, roots, ref_prefix: "#/$defs/")
      visited = Set.new
      queue = roots.dup

      while (name = queue.shift)
        next unless definitions.key?(name)
        next unless visited.add?(name)

        collect_refs(definitions[name]).each do |ref|
          queue << ref.split(ref_prefix).last if ref.start_with?(ref_prefix)
        end
      end

      definitions.slice(*visited.to_a)
    end

    # Every `$ref` string anywhere inside a JSON document.
    #
    # @param node [Object]
    # @return [Set<String>]
    def collect_refs(node, found = Set.new)
      case node
      when Hash
        node.each do |key, value|
          if key == "$ref" && value.is_a?(String)
            found << value
          else
            collect_refs(value, found)
          end
        end
      when Array
        node.each { |item| collect_refs(item, found) }
      end

      found
    end

    def deep_dup(value)
      case value
      when Hash then value.each_with_object({}) { |(k, v), copy| copy[k] = deep_dup(v) }
      when Array then value.map { |item| deep_dup(item) }
      else value
      end
    end
  end
end
