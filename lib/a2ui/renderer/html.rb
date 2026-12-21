# frozen_string_literal: true

require "action_view"

module A2ui
  module Renderer
    # Draws a surface as HTML on the server.
    #
    # The reference renderers keep surface state in the browser and let a
    # framework reconcile the DOM. Rails already has a way to push HTML, so
    # this walks the component tree and produces markup instead - no client
    # state, no second rendering stack.
    #
    # Two things a partially arrived surface needs, both borrowed from the
    # reference renderers: a component that has not been sent yet leaves a
    # placeholder rather than an error, and a component naming a type the
    # catalog does not have says so in place instead of failing the whole
    # surface.
    class Html
      include ActionView::Helpers::TagHelper
      include ActionView::Helpers::OutputSafetyHelper

      # A tree can reference itself - a Card whose child is its own ancestor.
      # The browser would recurse until it died; this stops and says where.
      MAX_DEPTH = 50

      # Input names are scoped so that JSON pointers arrive as one nested
      # parameter rather than scattered across the top level of a request.
      DEFAULT_FIELD_SCOPE = "fields"

      # Action buttons are scoped the same way, so that one parameter carries
      # both which component was activated and which of its events fired.
      DEFAULT_ACTION_SCOPE = "trigger"

      class << self
        # Component name to renderer class, for every Html not given its own.
        # Set it once at boot to draw a whole application your way:
        #
        #   A2ui::Renderer::Html.default_components =
        #     A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Button" => BrandedButton)
        #
        # @return [Hash{String => Class}]
        def default_components
          @default_components || Components::Default::COMPONENTS
        end

        attr_writer :default_components
      end

      attr_reader :surface, :functions, :binder, :components, :action_path, :field_scope, :action_scope

      # @param surface [Surface] the surface to draw
      # @param functions [Functions] the function library for bindings
      # @param components [Hash{String => Class}] component name to renderer;
      #   Html.default_components when nil
      # @param action_path [String, nil] where interactions post back to; when
      #   nil the surface renders as a read-only view
      # @param field_scope [String, nil] the parameter inputs are nested under
      # @param action_scope [String] the parameter action buttons post under
      def initialize(surface:, functions: Functions.new, components: nil, action_path: nil,
        field_scope: DEFAULT_FIELD_SCOPE, action_scope: DEFAULT_ACTION_SCOPE)
        @surface = surface
        @functions = functions
        @components = components || self.class.default_components
        @action_path = action_path
        @field_scope = field_scope
        @action_scope = action_scope
        @binder = PropertyBinder.new(catalog: surface.catalog, functions: functions)
        @binders = { surface.catalog.catalog_id => @binder }
      end

      # @return [ActiveSupport::SafeBuffer] the surface, root first
      def render
        body = render_component(Surface::ROOT_ID, surface.context(functions), 0)

        tag.div(
          body,
          class: "a2ui-surface",
          data: { a2ui_surface: surface.id, a2ui_catalog: surface.catalog.catalog_id }
        )
      end

      # Draws one component in a data scope.
      #
      # @param component_id [String]
      # @param context [DataContext]
      # @param depth [Integer]
      # @return [ActiveSupport::SafeBuffer]
      def render_component(component_id, context, depth = 0)
        return too_deep(component_id) if depth > MAX_DEPTH

        component = surface.component(component_id)
        return placeholder(component_id) if component.nil?

        # ponytail: renderers are found by name alone, so a name two catalogs
        # define draws the same way; key them by catalog if that ever differs.
        renderer = components[component.type]
        binder = binder_for(component)
        return unknown(component) if renderer.nil? || binder.nil?

        renderer.new(
          html: self,
          component: component,
          properties: binder.bind(component, context),
          context: context,
          depth: depth
        ).render
      end

      # Draws a child produced by binding - a component together with the data
      # scope it belongs in, which is how one definition draws a whole list.
      #
      # @param child [PropertyBinder::Child]
      # @param depth [Integer]
      # @return [ActiveSupport::SafeBuffer]
      def render_child(child, depth)
        scope = DataContext.new(data_model: surface.data_model, path: child.path, functions: functions,
          specification: Specification.for(surface.catalog.version))

        render_component(child.id, scope, depth + 1)
      end

      # @return [Boolean] whether interactions can be sent anywhere
      def interactive?
        !action_path.nil?
      end

      private

      # A component binds by its own catalog, which says how its properties
      # behave. Nil when it names a catalog this surface does not hold.
      def binder_for(component)
        catalog = surface.catalog_for(component) or return nil

        @binders[catalog.catalog_id] ||= PropertyBinder.new(catalog: catalog, functions: functions)
      end

      # A component the agent has referenced but not sent yet. Streaming makes
      # this the normal case, not an error.
      def placeholder(component_id)
        tag.div(
          "",
          class: "a2ui-placeholder",
          data: { a2ui_awaiting: component_id },
          aria: { busy: "true" }
        )
      end

      def unknown(component)
        tag.div(
          "Unknown component: #{component.type}",
          class: "a2ui-error",
          data: { a2ui_component: component.id }
        )
      end

      def too_deep(component_id)
        tag.div(
          "Component tree too deep at #{component_id}",
          class: "a2ui-error",
          data: { a2ui_component: component_id }
        )
      end
    end
  end
end
