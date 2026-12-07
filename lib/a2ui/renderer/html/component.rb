# frozen_string_literal: true

module A2ui
  module Renderer
    class Html
      # Base class for drawing one catalog component.
      #
      # Subclass it to change how a component looks, or to draw one your own
      # catalog defines, and map the component name to the subclass:
      #
      #   class BrandedButton < A2ui::Renderer::Html::Component
      #     def render
      #       tag.button(children_html, class: "btn btn-primary", **action_attributes)
      #     end
      #   end
      #
      #   A2ui::Renderer::Html.default_components =
      #     A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Button" => BrandedButton)
      class Component
        include ActionView::Helpers::TagHelper
        include ActionView::Helpers::OutputSafetyHelper

        # Layout keywords the protocol uses, in the CSS spelling flexbox wants.
        JUSTIFY = {
          "start" => "flex-start", "center" => "center", "end" => "flex-end",
          "spaceBetween" => "space-between", "spaceAround" => "space-around",
          "spaceEvenly" => "space-evenly", "stretch" => "stretch"
        }.freeze

        ALIGN = {
          "start" => "flex-start", "center" => "center", "end" => "flex-end", "stretch" => "stretch"
        }.freeze

        attr_reader :html, :component, :properties, :context, :depth

        def initialize(html:, component:, properties:, context:, depth: 0)
          @html = html
          @component = component
          @properties = properties
          @context = context
          @depth = depth
        end

        # @return [ActiveSupport::SafeBuffer]
        def render
          raise NotImplementedError, "#{self.class.name} must implement #render"
        end

        private

        # @return [String] the component's id on the surface
        def id
          component.id
        end

        # @return [String] the catalog name of this component
        def type
          component.type
        end

        # @param name [String]
        # @return [Object, nil] a bound property
        def property(name)
          properties[name]
        end

        # @param name [String]
        # @return [String] a bound property as display text
        def text_property(name)
          Coercion.to_text(properties[name])
        end

        # @return [Array<PropertyBinder::Child>]
        def children
          Array(properties["children"])
        end

        # @return [ActiveSupport::SafeBuffer] every child, drawn in order
        def children_html
          safe_join(children.map { |child| html.render_child(child, depth) })
        end

        # @param component_id [String, nil]
        # @return [ActiveSupport::SafeBuffer, nil] one child, drawn in this scope
        def child_html(component_id = properties["child"])
          return nil if component_id.nil?

          html.render_component(component_id, context, depth + 1)
        end

        # The attributes every component carries, so a host can find a
        # component in the DOM and style by type.
        #
        # @param extra [Hash]
        # @return [Hash]
        def base_attributes(**extra)
          classes = [ "a2ui-#{type.underscore.dasherize}", extra.delete(:class) ].compact
          styles = [ weight_style, extra.delete(:style) ].compact.join(" ").presence

          { class: classes, style: styles, data: { a2ui_component: id }.merge(extra.delete(:data) || {}) }
            .compact
            .merge(extra)
        end

        # A component's share of the space along its parent's main axis.
        def weight_style
          weight = properties["weight"]
          return nil if weight.nil?

          "flex: #{weight};"
        end

        # What a component posts back when the user interacts with it.
        #
        # A surface can hold many controls inside one form, and the only thing
        # the form cannot work out by itself is which one was activated. A
        # submit button already answers that: the browser posts the name and
        # value of the button that was pressed and of no other. Naming it for
        # the component and valuing it with the event means an interaction
        # needs no script at all - the host reads both from one parameter.
        #
        # The same facts stay on the element as data attributes, where they
        # are readable by anything inspecting the markup.
        #
        # @param action [Hash, nil] the bound action
        # @return [Hash]
        def action_attributes(action = properties["action"])
          return {} unless html.interactive?

          event = action.is_a?(Hash) ? action["event"] : nil
          return {} if event.nil?

          {
            name: "#{html.action_scope}[#{id}]",
            value: event["name"],
            data: {
              a2ui_action: event["name"],
              a2ui_source: id,
              a2ui_context: JSON.generate(event["context"] || {})
            }
          }
        end

        # The data path an input writes to, used as its form field name so a
        # submission can be applied back to the data model.
        #
        # @param name [String] the property that holds the binding
        # @return [String, nil]
        def binding_path(name = "value")
          binding = component.properties[name]
          path = binding[context.specification.path_key] if binding.is_a?(Hash)
          return nil unless path.is_a?(String)

          context.resolve_path(path)
        end

        # The form field name for an input, which carries the pointer it
        # writes to so a submission can be applied straight to the data model.
        #
        # @param name [String]
        # @return [String, nil]
        def field_name(name = "value")
          pointer = binding_path(name)
          return nil if pointer.nil?
          return pointer if html.field_scope.nil?

          "#{html.field_scope}[#{pointer}]"
        end

        # @return [Boolean] whether this component's own checks passed
        def valid?
          properties["isValid"] != false
        end

        # @return [Array<String>]
        def validation_errors
          Array(properties["validationErrors"])
        end

        # @return [ActiveSupport::SafeBuffer, nil]
        def validation_html
          return nil if valid? || validation_errors.empty?

          tag.div(safe_join(validation_errors.map { |message| tag.span(message) }), class: "a2ui-validation-errors")
        end
      end
    end
  end
end
