# frozen_string_literal: true

module A2ui
  module Renderer
    # Resolves a component's dynamic values against a surface's data.
    #
    # Every value in an A2UI component is one of three things: a literal, a
    # `{"path": ...}` binding, or a `{"call": ..., "args": {...}}` function
    # call (`@path` and `@call` in v1.0). This turns any of them into a
    # concrete value.
    #
    # A context also carries a scope. Children generated from a list template
    # get a context rooted at their own item, so a component written once with
    # `{"path": "title"}` reads `/restaurants/0/title` for the first item and
    # `/restaurants/1/title` for the second.
    class DataContext
      # Resolves nothing. Used when a caller has no function library, so that
      # an unknown call fails loudly rather than silently becoming nil.
      NO_FUNCTIONS = lambda do |name, _args, _context|
        raise ExpressionError.new("No function library is configured; cannot call #{name.inspect}.", expression: name)
      end

      attr_reader :data_model, :path, :functions, :specification

      # @param data_model [DataModel] the surface's data
      # @param path [String] the absolute path this context is scoped to
      # @param functions [#call] invoked as (name, args, context) for a
      #   `{"call": ...}` value
      # @param specification [Specification] whose keys mark a binding or a call
      def initialize(data_model:, path: "/", functions: NO_FUNCTIONS,
        specification: Specification.for(Constants::DEFAULT_VERSION))
        @data_model = data_model
        @path = path
        @functions = functions
        @specification = specification
      end

      # @param value [Object] a literal, a binding, or a function call
      # @return [Object] the resolved value
      def resolve(value)
        return value unless value.is_a?(Hash)

        if value.key?(specification.path_key)
          data_model.get(resolve_path(value[specification.path_key]))
        elsif value.key?(specification.call_key)
          invoke(value)
        else
          value
        end
      end

      # Resolves a value and coerces it for display, following the protocol's
      # type-conversion rules: nil is empty, objects and arrays are JSON.
      #
      # @param value [Object]
      # @return [String]
      def resolve_text(value)
        Coercion.to_text(resolve(value))
      end

      # @param relative [String] an absolute or relative path
      # @return [String] the absolute path it refers to from here
      def resolve_path(relative)
        return relative if relative.to_s.start_with?("/")
        return path if relative.to_s.empty? || relative == "."

        base = path.to_s
        base = base[0..-2] if base.end_with?("/") && base.length > 1
        base = "" if base == "/"

        "#{base}/#{relative}"
      end

      # @param relative [String]
      # @return [Object, nil]
      def get(relative)
        data_model.get(resolve_path(relative))
      end

      # @param relative [String]
      # @param value [Object]
      # @return [void]
      def set(relative, value)
        data_model.set(resolve_path(relative), value)
      end

      # A context scoped one level deeper - how a list gives each of its
      # items its own view of the data.
      #
      # @param relative [String]
      # @return [DataContext]
      def nested(relative)
        self.class.new(data_model: data_model, path: resolve_path(relative), functions: functions,
          specification: specification)
      end

      # Resolves the bindings inside an action so the renderer can report what
      # the user did with concrete values.
      #
      # Only one level of the event context is resolved, which is all the
      # schema allows: a context value is a single dynamic value, never a
      # nested structure of them.
      #
      # @param action [Hash]
      # @return [Hash]
      def resolve_action(action)
        return action unless action.is_a?(Hash)

        if action.key?("event")
          event = action["event"] || {}
          context = (event["context"] || {}).transform_values { |value| resolve(value) }

          { "event" => event.merge("context" => context) }
        elsif action.key?("functionCall")
          resolve(action["functionCall"])
        else
          action
        end
      end

      private

      def invoke(value)
        name = value[specification.call_key]
        args = (value["args"] || {}).transform_values { |argument| resolve(argument) }

        functions.call(name, args, self)
      end
    end
  end
end
