# frozen_string_literal: true

module A2ui
  module Renderer
    # Turns a component's raw properties into the values a template can draw.
    #
    # What arrives from an agent is a description: `{"path": "/booking/name"}`
    # rather than "Ada", a list template rather than four children, a rule
    # rather than a validation message. Binding is where those become
    # concrete, against the data the surface holds right now.
    class PropertyBinder
      # A child to render: which component, and the data scope to render it
      # in. A template produces one of these per item in its list, all naming
      # the same component with a different scope - which is how one
      # definition draws a whole list.
      Child = Struct.new(:id, :path, keyword_init: true)

      VALID_KEY = "isValid"
      ERRORS_KEY = "validationErrors"

      attr_reader :catalog, :functions

      def initialize(catalog:, functions: Functions.new)
        @catalog = catalog
        @functions = functions
        @behaviors = PropertyBehavior.for_catalog(catalog)
      end

      # @param component [Component]
      # @param context [DataContext] the scope to resolve against
      # @return [Hash] resolved properties, keyed as the catalog names them
      def bind(component, context)
        behaviors = @behaviors[component.type] || {}
        bound = {}

        component.properties.each do |name, value|
          behavior = behaviors[name] || PropertyBehavior::STATIC
          bound[name] = resolve(value, behavior, context, bound)
        end

        bound
      end

      # @param type [String] a component name
      # @return [Hash{String => PropertyBehavior::Behavior}]
      def behaviors_for(type)
        @behaviors[type] || {}
      end

      private

      def resolve(value, behavior, context, bound)
        return value if value.nil?

        case behavior.kind
        when :dynamic then context.resolve(value)
        when :action then context.resolve_action(value)
        when :child then value
        when :child_list then resolve_children(value, context)
        when :checkable then resolve_checks(value, context, bound)
        when :array then resolve_array(value, behavior, context, bound)
        when :object then resolve_object(value, behavior, context, bound)
        else value
        end
      end

      # A child list is either a fixed set of ids, or a template: one
      # component id and a path to a list, drawn once per item.
      def resolve_children(value, context)
        case value
        when Array
          value.filter_map { |id| Child.new(id: id, path: context.path) if id.is_a?(String) }
        when Hash then resolve_template(value, context)
        else value
        end
      end

      def resolve_template(template, context)
        component_id = template["componentId"]
        return [] if component_id.nil?

        items = context.resolve({ "path" => template["path"] })
        return [] unless items.is_a?(Array)

        scope = context.nested(template["path"].to_s)

        items.each_index.map { |index| Child.new(id: component_id, path: scope.nested(index.to_s).path) }
      end

      # Validation rules are evaluated here so a component only has to draw
      # the outcome: whether it is valid, and what to say if it is not.
      def resolve_checks(rules, context, bound)
        evaluated = Array(rules).map do |rule|
          condition = rule.is_a?(Hash) ? rule["condition"] : rule
          message = rule.is_a?(Hash) ? rule["message"] : nil

          { valid: Coercion.to_boolean(context.resolve(condition)), message: message }
        end

        failed = evaluated.reject { |check| check[:valid] }
        bound[VALID_KEY] = failed.empty?
        bound[ERRORS_KEY] = failed.filter_map { |check| check[:message] }

        rules
      end

      def resolve_array(value, behavior, context, bound)
        return value unless value.is_a?(Array)

        value.map { |item| resolve(item, behavior.element || PropertyBehavior::STATIC, context, bound) }
      end

      def resolve_object(value, behavior, context, bound)
        return value unless value.is_a?(Hash)

        shape = behavior.shape || {}
        value.to_h do |key, nested|
          [ key, resolve(nested, shape[key] || PropertyBehavior::STATIC, context, bound) ]
        end
      end
    end
  end
end
