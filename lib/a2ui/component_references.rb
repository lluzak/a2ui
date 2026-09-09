# frozen_string_literal: true

require "set"

module A2ui
  # Which component properties name other components, read from the catalog.
  #
  # Trees are flat: a Row names its children by id rather than containing
  # them. A property is a reference when its schema bottoms out in
  # `ComponentId`, `Child` or `ChildList`, so a host-defined component works
  # without changes here.
  module ComponentReferences
    # The reference-bearing properties of one component type.
    #
    # @!attribute single
    #   @return [Set<String>] properties naming exactly one component
    # @!attribute list
    #   @return [Set<String>] properties naming several components
    # @!attribute nested
    #   @return [Hash{String => Set<String>}] for list properties whose items
    #     are objects, the sub-keys inside each item that hold the reference
    Fields = Struct.new(:single, :list, :nested) do
      def reference?(property)
        single.include?(property) || list.include?(property)
      end
    end

    module_function

    # Builds the reference map for every component a catalog defines, from
    # how the catalog types each property.
    #
    # @param catalog [Catalog]
    # @return [Hash{String => Fields}] keyed by component name; components
    #   with no reference properties are omitted
    def extract_fields(catalog)
      PropertyBehavior.for_catalog(catalog).each_with_object({}) do |(component_name, behaviors), map|
        fields = fields_from(behaviors)
        map[component_name] = fields if fields.single.any? || fields.list.any?
      end
    end

    # @api private
    def fields_from(behaviors)
      fields = Fields.new(Set.new, Set.new, {})

      behaviors.each do |property, behavior|
        case behavior.kind
        when :child then fields.single << property
        when :child_list then fields.list << property
        when :array then collect_from_array(fields, property, behavior.element)
        end
      end

      fields
    end

    # A list of objects can still carry references - Tabs holds a list of
    # {title, child} pairs, where only `child` is an id.
    #
    # @api private
    def collect_from_array(fields, property, element)
      return if element.nil?

      if element.structural?
        fields.list << property
        return
      end

      return unless element.kind == :object

      element.shape.each do |sub_key, sub_behavior|
        next unless sub_behavior.structural?

        fields.list << property
        (fields.nested[property] ||= Set.new) << sub_key
      end
    end

    # Walks one component instance and yields every component id it points
    # at, together with the property path the id was found on.
    #
    # @param component [Hash] a component as it appears in a message
    # @param fields_map [Hash{String => Fields}]
    # @yieldparam referenced_id [String]
    # @yieldparam property_path [String]
    # @return [Enumerator] when no block is given
    def each_reference(component, fields_map, &block)
      return enum_for(:each_reference, component, fields_map) unless block

      component_type = component["component"]

      if component_type.is_a?(String)
        walk_properties(component_type, component, fields_map, &block)
      elsif component_type.is_a?(Hash) && component_type.any?
        # Some catalogs nest properties under the component name instead of
        # spreading them across the envelope.
        nested_type, properties = component_type.first
        walk_properties(nested_type, properties, fields_map, &block)
      end
    end

    # @api private
    def walk_properties(component_type, properties, fields_map, &block)
      return unless properties.is_a?(Hash)

      fields = fields_map[component_type]
      return if fields.nil?

      properties.each do |property, value|
        next unless fields.reference?(property)

        extract_pointers(value, property, fields, &block)
      end
    end

    # @api private
    def extract_pointers(value, path, fields, &block)
      case value
      when String
        block.call(value, path)
      when Array
        value.each_with_index do |item, index|
          item_path = item.is_a?(String) && !path.include?("[") ? path : "#{path}[#{index}]"
          extract_pointers(item, item_path, fields, &block)
        end
      when Hash
        extract_pointers_from_hash(value, path, fields, &block)
      end
    end

    # @api private
    def extract_pointers_from_hash(value, path, fields, &block)
      # A child template names its template component under `componentId`;
      # everything else inside the template is data binding, not a reference.
      if value.key?("componentId")
        id = value["componentId"]
        block.call(id, "#{path}.componentId") if id.is_a?(String)
        return
      end

      top_property = path.split("[").first.split(".").first
      allowed_sub_keys = fields.nested[top_property]

      if allowed_sub_keys && !path.include?(".")
        value.each do |sub_key, sub_value|
          next unless allowed_sub_keys.include?(sub_key)

          extract_pointers(sub_value, "#{path}.#{sub_key}", fields, &block)
        end
      else
        value.each { |sub_key, sub_value| extract_pointers(sub_value, "#{path}.#{sub_key}", fields, &block) }
      end
    end
  end
end
