# frozen_string_literal: true

require "set"

module A2ui
  # Structural checks JSON Schema cannot express: duplicate ids, dangling
  # child references, a missing `root`, and malformed data paths. A payload
  # can satisfy every schema in the specification and still fail these.
  module IntegrityChecker
    # JSON pointer syntax, relaxed to also accept a leading path segment
    # without a slash (`user/name` as well as `/user/name`).
    PATH_PATTERN = %r{\A(?:(?:/(?:[^~/]|~[01])*)*|(?:[^~/]|~[01])+(?:/(?:[^~/]|~[01])*)*)\z}

    # Both versions' spellings. v1.0 still has bare `path` on a list
    # template and in updateDataModel, so either may appear in its payloads.
    PATH_KEYS = %w[path @path].freeze
    CALL_KEYS = %w[call @call].freeze

    module_function

    # @param component_groups [Array<Array<Hash>>] the component lists of the
    #   payload, one array per message that carries components
    # @param fields_map [Hash{String => ComponentReferences::Fields}]
    # @param root_id [String] the id the renderer starts drawing from
    # @param allow_dangling_references [Boolean] set when the payload updates
    #   a surface the renderer already holds components for
    # @param allow_missing_root [Boolean] as above, for the root itself
    # @raise [IntegrityError]
    def check_components!(component_groups, fields_map, root_id: Constants::ROOT_ID,
      allow_dangling_references: false, allow_missing_root: false)
      # Ids must be unique within a message, but a later message may redefine
      # a component it already sent - that is how an incremental update
      # replaces part of a surface.
      ids = component_groups.each_with_object(Set.new) do |components, all_ids|
        all_ids.merge(collect_ids(components))
      end

      # An incremental update may legitimately point at ids the renderer
      # already has, so there is nothing left to check against.
      return if allow_dangling_references

      unless allow_missing_root || ids.include?(root_id)
        raise IntegrityError.new(
          "Missing root component: no component has id=#{root_id.inspect}.",
          details: [ ErrorDetail.new("components", "missing_field", "No component has id=#{root_id.inspect}.") ]
        )
      end

      component_groups.each { |components| check_references!(components, fields_map, ids) }
    end

    # @api private
    def collect_ids(components)
      components.each_with_object(Set.new) do |component, ids|
        id = component["id"]
        next if id.nil?

        unless ids.add?(id)
          raise IntegrityError.new(
            "Duplicate component ID: #{id}",
            details: [ ErrorDetail.new("components", "invalid_value", "Duplicate component ID: #{id}") ]
          )
        end
      end
    end

    # @api private
    def check_references!(components, fields_map, ids)
      components.each do |component|
        component_id = component.fetch("id", "Unknown")

        ComponentReferences.each_reference(component, fields_map) do |referenced_id, property|
          next if ids.include?(referenced_id)

          message = "Component #{component_id.inspect} references non-existent component " \
            "#{referenced_id.inspect} in field #{property.inspect}"
          raise IntegrityError.new(
            message,
            details: [ ErrorDetail.new(property, "invalid_value", message) ]
          )
        end
      end
    end

    # Guards against payloads that nest without end and against malformed
    # data paths, either of which would otherwise surface as a stack overflow
    # or a silent mis-binding in the renderer.
    #
    # @param node [Object] any part of the payload
    # @raise [RecursionError, ValidationError]
    def check_recursion_and_paths!(node, depth: 0, function_depth: 0)
      if depth > Constants::MAX_GLOBAL_DEPTH
        raise RecursionError.new(
          "Global recursion limit exceeded: depth > #{Constants::MAX_GLOBAL_DEPTH}"
        )
      end

      case node
      when Array
        node.each { |item| check_recursion_and_paths!(item, depth: depth + 1, function_depth: function_depth) }
      when Hash
        PATH_KEYS.each { |key| check_path!(node[key]) if node[key].is_a?(String) }
        descend_hash(node, depth, function_depth)
      end
    end

    # @api private
    def descend_hash(node, depth, function_depth)
      if function_call?(node)
        if function_depth >= Constants::MAX_FUNCTION_CALL_DEPTH
          raise RecursionError.new(
            "Recursion limit exceeded: function call depth > #{Constants::MAX_FUNCTION_CALL_DEPTH}"
          )
        end

        node.each do |key, value|
          next_function_depth = key == "args" ? function_depth + 1 : function_depth
          check_recursion_and_paths!(value, depth: depth + 1, function_depth: next_function_depth)
        end
      else
        node.each_value { |value| check_recursion_and_paths!(value, depth: depth + 1, function_depth: function_depth) }
      end
    end

    # @api private
    def function_call?(node)
      CALL_KEYS.any? { |key| node.key?(key) } && node.key?("args")
    end

    # @api private
    def check_path!(path)
      return if PATH_PATTERN.match?(path)

      raise ValidationError.new(
        "Invalid path syntax: #{path.inspect}",
        details: [ ErrorDetail.new("path", "invalid_value", "Invalid path syntax: #{path.inspect}") ]
      )
    end
  end
end
