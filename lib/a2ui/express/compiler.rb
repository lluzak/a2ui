# frozen_string_literal: true

require "set"

module A2ui
  module Express
    # Compiles one Express block into messages of the catalogs' version.
    # With several catalogs a name resolves against the one that defines it,
    # and each compiled component and call names its catalog.
    # Ported from upstream's ExpressCompiler; conformance/agent/express/compiler.yaml
    # states the rules.
    class Compiler
      DEFAULT_SURFACE_ID = "default_surface"
      EVENT_KEYWORDS = %w[userMessage context].freeze
      EXTENSION_KEY = /\A#{Parser::IDENTIFIER}\z/

      Scope = Struct.new(:surface_id, :send_data_model, :update, :extensions, :symbols, :data)
      DeleteSurface = Struct.new(:surface_id)
      StandaloneCall = Struct.new(:node, :scope)

      # A scope's components and data, compiled. A stream parser compares
      # these across chunks; #compile turns them into messages.
      CompiledScope = Struct.new(:surface_id, :update, :send_data_model, :extensions, :components, :data) do
        def creates?
          !update && components.any? { |component| component["id"] == "root" }
        end
      end
      CompiledCall = Struct.new(:message)

      # A variable no statement assigns yet. Streaming holds what names one.
      class UndefinedVariable < ValidationError; end

      # @param catalogs [Catalog, Array<Catalog>]
      # @raise [CatalogError] for catalogs Express cannot compile together
      def initialize(catalogs)
        @schemas = Schema.all(catalogs)
        @multi = @schemas.size > 1
        # The schema of the component being compiled.
        @schema = @schemas.values.first
        specification = @schema.specification
        @version = specification.protocol_version
        @v1 = @schema.v1?
        @path_key = specification.path_key
        @call_key = specification.call_key
      end

      # @param source [String] the contents of one block
      # @param surface_id [String] the surface a block that names none targets
      # @return [Array<Hash>]
      # @raise [ParseError] when the block cannot be read
      # @raise [ValidationError] when it names what the catalog does not admit
      def compile(source, surface_id: DEFAULT_SURFACE_ID)
        compiled = units(source, surface_id: surface_id)
        raise ParseError, "Root target 'root' is not defined." if compiled.empty?

        compiled.flat_map { |unit| messages_for(unit) }
      end

      # @param partial [Boolean] the source is the statements of a block
      #   still arriving: a component, data value or call naming a variable
      #   not assigned yet is left out rather than rejected
      # @return [Array<CompiledScope, DeleteSurface, CompiledCall, nil>]
      def units(source, surface_id: DEFAULT_SURFACE_ID, partial: false)
        @partial = partial
        @hoisted = []
        @inline_counter = 0
        @call_counter = 0
        @resolving = Set.new
        @used_ids = Set.new
        @active_value_path = nil

        # A call still waiting on a variable keeps its place as nil.
        build_units(Parser.parse(SourceRepair.call(source)), surface_id).map do |unit|
          case unit
          when DeleteSurface then unit
          when StandaloneCall then holding { CompiledCall.new(compile_standalone_call(unit)) }
          else compile_scope(unit)
          end
        end
      end

      # @param unit [CompiledScope, DeleteSurface, CompiledCall]
      # @return [Array<Hash>]
      def messages_for(unit)
        case unit
        when DeleteSurface then [ message("deleteSurface", { "surfaceId" => unit.surface_id }) ]
        when CompiledCall then [ unit.message ]
        else unit.creates? ? create_messages(unit) : update_messages(unit)
        end
      end

      # @return [Hash] one message of the catalog's version
      def message(type, body)
        { "version" => @version, type => body }
      end

      # The messages that create a surface. v1.0 carries the components and
      # data in createSurface; before it they follow in their own messages.
      def surface_messages(create, components, data_model)
        if @v1
          create["components"] = components
          create["dataModel"] = data_model unless data_model.empty?
          return [ message("createSurface", create) ]
        end

        messages = [ message("createSurface", create),
          message("updateComponents", { "surfaceId" => create["surfaceId"], "components" => components }) ]
        unless data_model.empty?
          messages << message("updateDataModel", { "surfaceId" => create["surfaceId"], "path" => "/", "value" => data_model })
        end
        messages
      end

      private

      # A mixin property's key: `@checks` from v1.0, `checks` before.
      def envelope(name)
        @v1 ? "@#{name}" : name
      end

      def v1!(what)
        return if @v1

        raise ValidationError, "#{what}, which needs A2UI v1.0 or later (target version is #{@version})."
      end

      # Runs the block, or while streaming returns nil when it names a
      # variable not assigned yet.
      def holding
        yield
      rescue UndefinedVariable
        raise unless @partial

        nil
      end

      def build_units(statements, surface_id)
        units = []
        scope = nil
        statements.each do |statement|
          if statement.is_a?(Assignment)
            units << (scope = new_scope(surface_id)) unless scope
            if statement.target.start_with?("$")
              scope.data.delete(statement.target)
              scope.data[statement.target] = statement.value
            else
              scope.symbols[statement.target] = statement.value
            end
            next
          end

          node = statement.value
          next unless node.is_a?(Call)

          case node.name
          when "surface" then units << (scope = open_scope(node, surface_id))
          when "deleteSurface"
            target = string_arg(node, 0, "surfaceId")
            raise ValidationError, "deleteSurface() requires the id of the surface to delete." unless target

            units << DeleteSurface.new(target)
          else units << StandaloneCall.new(node, scope)
          end
        end
        units
      end

      def new_scope(surface_id)
        Scope.new(surface_id, nil, false, nil, {}, {})
      end

      def string_arg(node, index, key)
        value = node.kwargs.key?(key) ? node.kwargs[key] : node.args[index]
        return if value.nil?
        raise ValidationError, "#{node.name}() argument '#{key}' must be a string, got: #{value.inspect}" unless value.is_a?(String)

        value
      end

      def open_scope(node, default_surface_id)
        scope = new_scope(string_arg(node, 0, "surfaceId") || default_surface_id)
        catalog_id = string_arg(node, 1, "catalogId")
        if catalog_id && @multi
          raise ValidationError, "surface() names catalog '#{catalog_id}', but a surface names no catalog when several " \
            "catalogs are active. Remove the catalog from the line and add catalogId only to components and function " \
            "calls whose name several catalogs define."
        end
        schema_for(catalog_id) if catalog_id

        scope.send_data_model = boolean_kwarg(node, "sendDataModel")
        scope.update = boolean_kwarg(node, "update") || false
        if node.kwargs.key?("extensions")
          v1!("surface() sets extensions")
          raise ValidationError, "surface() with update=true does not accept extensions." if scope.update

          scope.extensions = node.kwargs["extensions"]
        end
        scope
      end

      def boolean_kwarg(node, key)
        value = node.kwargs[key]
        return value if value.nil? || value == true || value == false

        raise ValidationError, "#{key} must be true or false, got: #{node.name}(#{key}=#{value.inspect})"
      end

      def compile_scope(scope)
        components = compile_components(scope)
        data = scope.data.filter_map do |path, value|
          compiled = holding { [ compile_value(value, scope.symbols) ] }
          [ "/#{strip_path(path)}", compiled.first ] if compiled
        end
        extensions = scope.extensions && compile_extensions(scope.extensions, scope.symbols, "surface()")
        CompiledScope.new(scope.surface_id, scope.update, scope.send_data_model, extensions, components, data)
      end

      def create_messages(unit)
        data_model = {}
        unit.data.each { |pointer, value| set_path(data_model, pointer, value) }

        create = { "surfaceId" => unit.surface_id }
        create["catalogId"] = @schemas.keys.first unless @multi
        create["sendDataModel"] = unit.send_data_model unless unit.send_data_model.nil?
        create["metadata"] = { "extensions" => unit.extensions } if unit.extensions
        surface_messages(create, unit.components, data_model)
      end

      # Components without a root update a surface the renderer already shows.
      def update_messages(unit)
        if unit.extensions
          raise ValidationError, "surface() extensions require a surface-creating scope with a root component."
        end

        updates = unit.data.map do |pointer, value|
          raise ValidationError, "Cannot assign a non-map value to the root data path '$/'." if pointer == "/" && !value.is_a?(Hash)

          message("updateDataModel", { "surfaceId" => unit.surface_id, "path" => pointer, "value" => value })
        end
        return updates if unit.components.empty? && updates.any?
        raise ParseError, "Root target 'root' is not defined." if unit.components.empty?

        [ message("updateComponents", { "surfaceId" => unit.surface_id, "components" => unit.components }), *updates ]
      end

      def compile_components(scope)
        @used_ids.clear
        scope.symbols.each do |name, node|
          next unless node.is_a?(Call) && component?(node.name)

          id = component_id(name, node)
          raise ValidationError, "Duplicate component ID '#{id}'." unless @used_ids.add?(id)
        end

        scope.symbols.flat_map do |name, node|
          compiled = holding { compile_component(name, node, scope.symbols) }
          hoisted = @hoisted
          @hoisted = []
          compiled ? [ compiled, *hoisted ] : []
        end
      end

      def strip_path(path)
        path.delete_prefix("$").delete_prefix("/")
      end

      ARRAY_INDEX = /\A(?:0|[1-9][0-9]*)\z/
      MAX_ARRAY_INDEX = 10_000

      def set_path(data, path, value)
        keys = strip_path(path).split("/")
        if keys.empty?
          raise ValidationError, "Cannot set root data model #{path.inspect} to a non-map value." unless value.is_a?(Hash)

          return data.replace(value)
        end

        container = keys[0..-2].each_with_index.reduce(data) do |current, (key, i)|
          step(current, key, keys[i + 1].match?(ARRAY_INDEX), path)
        end
        container.is_a?(Hash) ? container[keys.last] = value : container[array_index(keys.last, path)] = value
      end

      def step(current, key, list_next, path)
        key = array_index(key, path) if current.is_a?(Array)
        existing = current[key]
        return current[key] = (list_next ? [] : {}) if existing.nil?
        return existing if existing.is_a?(Hash) || existing.is_a?(Array)

        raise ValidationError, "Cannot set path #{path.inspect}: segment #{key.inspect} is a primitive value."
      end

      def array_index(segment, path)
        unless segment.match?(ARRAY_INDEX)
          raise ValidationError, "Cannot use non-numeric segment #{segment.inspect} on an array in path #{path.inspect}."
        end
        raise ValidationError, "Cannot set path #{path.inspect}: array index #{segment} is too large." if segment.to_i > MAX_ARRAY_INDEX

        segment.to_i
      end

      def compile_standalone_call(unit)
        raise ValidationError, "Standalone function calls are not supported in A2UI #{@version}" unless @v1

        @call_counter += 1
        node = unit.node
        call_id = "call_#{@call_counter}"
        if node.kwargs.key?("functionCallId")
          call_id = node.kwargs["functionCallId"]
          unless call_id.is_a?(String) && !call_id.empty?
            raise ValidationError, "functionCallId must be a non-empty string, got: #{call_id.inspect}"
          end

          node = Call.new(node.name, node.args, node.kwargs.except("functionCallId"))
        end
        if node.name.start_with?("@")
          raise ValidationError, "System function '#{node.name}' cannot be called as a standalone statement, " \
            "since a renderer function call names a catalog function."
        end

        compiled = compile_value(node, unit.scope ? unit.scope.symbols : {})
        unless compiled.is_a?(Hash) && compiled.key?(@call_key)
          raise ValidationError, "Standalone statement did not compile to a valid function call: #{compiled.inspect}"
        end

        message("callRendererFunction", {
          "functionCallId" => call_id,
          "callFunction" => {
            "catalogId" => compiled["catalogId"] || @schemas.keys.first,
            "@call" => compiled[@call_key],
            "args" => compiled["args"] || {}
          }
        })
      end

      def component?(name)
        @schemas.each_value.any? { |schema| schema.components.key?(name) }
      end

      def function?(name, catalog_id)
        return true if name.start_with?("@")
        return @schemas[catalog_id]&.functions&.key?(name) || false unless catalog_id.nil?

        @schemas.each_value.any? { |schema| schema.functions.key?(name) }
      end

      def schema_for(catalog_id)
        @schemas.fetch(catalog_id) do
          raise ValidationError, "Unknown catalog '#{catalog_id}'. Available catalogs: #{@schemas.keys.inspect}"
        end
      end

      # An explicit catalogId wins; otherwise exactly one catalog must define
      # the name.
      #
      # @return [Array(Schema, String)] the catalog the name resolves against,
      #   and the catalogId to write on what it compiles to, if any
      def resolve(kind, name, catalog_id, target, label)
        defined = ->(schema) { (kind == :component ? schema.components : schema.functions).key?(name) }
        unless catalog_id.nil?
          raise ValidationError, "#{target} catalogId must be a string, got: #{catalog_id.inspect}" unless catalog_id.is_a?(String)
          unless @v1
            raise ValidationError, "#{target} sets catalogId, but A2UI #{@version} only allows catalogId on the surface. " \
              "Per-component and per-function catalogId overrides need A2UI v1.0 or later."
          end
          schema = schema_for(catalog_id)
          raise ValidationError, "Unknown #{label} '#{name}' not defined in catalog '#{catalog_id}'." unless defined.call(schema)

          return [ schema, catalog_id ]
        end

        matches = @schemas.select { |_, schema| defined.call(schema) }
        if matches.size > 1
          raise ValidationError, "#{label.capitalize} '#{name}' is defined in several catalogs: #{matches.keys.inspect}. " \
            "Name the catalog to use with a catalogId argument."
        end
        if matches.empty?
          where = @multi ? "any catalog: #{@schemas.keys.inspect}" : "catalog '#{@schemas.keys.first}'"
          raise ValidationError, "Unknown #{label} '#{name}' not defined in #{where}."
        end

        [ matches.values.first, (matches.keys.first if @multi) ]
      end

      def with_schema(schema)
        outer = @schema
        @schema = schema
        yield
      ensure
        @schema = outer
      end

      def component_id(name, node)
        return name unless node.is_a?(Call) && node.kwargs.key?("id")

        id = node.kwargs["id"]
        raise ValidationError, "Component id must be a non-empty string, got: #{id.inspect}" unless id.is_a?(String) && !id.empty?
        if @v1 && !id.match?(EXTENSION_KEY)
          raise ValidationError, "Component id #{id.inspect} is not a valid UAX 31 identifier."
        end

        id
      end

      def check?(value)
        value.is_a?(Check) || (value.is_a?(Array) && !value.empty? && value.all? { |item| check?(item) })
      end

      # @return [Hash, nil] the component a variable holds, or nil when it
      #   holds something that is substituted where it is named
      def compile_component(name, node, symbols)
        return unless node.is_a?(Call)

        kwargs = node.kwargs.dup
        if node.name.start_with?("@")
          system_function!(node.name, kwargs)
          return
        end

        catalog_id = kwargs.delete("catalogId")
        unless component?(node.name)
          return if (%w[Event _template].include?(node.name) && catalog_id.nil?) || function?(node.name, catalog_id)
        end

        schema, written_catalog_id = resolve(:component, node.name, catalog_id, "Component '#{node.name}'", "component")
        with_schema(schema) { compile_resolved(name, node, kwargs, written_catalog_id, symbols) }
      end

      def compile_resolved(name, node, kwargs, written_catalog_id, symbols)
        shape = @schema.component(node.name)
        properties = shape.properties
        id = component_id(name, node)
        kwargs.delete("id")
        extensions = properties.include?("extensions") ? nil : kwargs.delete("extensions")

        compiled = { "id" => id, "component" => node.name }
        compiled[envelope("catalogId")] = written_catalog_id if written_catalog_id
        if extensions
          compiled[envelope("metadata")] = { "extensions" => compile_extensions(extensions, symbols, "Component '#{node.name}'") }
        end

        positional = properties.include?("checks") && shape.custom_envelope.include?("checks") ? properties : properties - [ "checks" ]
        checks = []
        args = node.args.reject { |arg| check?(arg) && checks.concat(arg.is_a?(Array) ? arg : [ arg ]) }
        pairs = positional_pairs(node.name, id, args, positional, kwargs, shape)
        kwargs.each { |key, value| check?(value) ? checks.concat(value.is_a?(Array) ? value : [ value ]) : pairs << [ key, value ] }

        value_path = nil
        seen = Set.new
        pairs.each do |property, arg|
          unless properties.include?(property)
            raise ValidationError, "Property '#{property}' is not a valid property of component '#{node.name}'. " \
              "Component '#{node.name}' accepts properties: #{properties.sort.join(', ')}."
          end
          raise ValidationError, "Property '#{property}' of component '#{node.name}' was provided multiple times." unless seen.add?(property)
          next compiled[property] = nil if arg.is_a?(Skipped)

          compiled[property] = compile_property(node.name, id, property, arg, symbols)
          value_path = compiled[property] if property == "value" && resolves_to_path?(arg, symbols)
        end

        if checks.any? && !properties.include?("checks") && !shape.checkable
          raise ValidationError, "Component '#{node.name}' does not declare a 'checks' property, so it cannot take checks."
        end

        @active_value_path = value_path
        unless checks.empty?
          compiled[envelope("checks")] = checks.map do |check|
            condition, message = compile_check(check, symbols)
            { "condition" => condition, "message" => message }
          end
        end
        @active_value_path = nil

        shape.required.each do |required|
          next if compiled.key?(required)
          next if %w[checks @checks].include?(required) && !shape.custom_envelope.include?(required)

          raise ValidationError, "Component '#{node.name}' missing required property '#{required}'."
        end
        compiled.compact
      end

      # A number in a slot that takes none moves on to the one later numeric
      # property, when the slots it passes are optional enums: models write
      # `Text("Hi", 2)` meaning the weight, not the variant.
      def positional_pairs(component_name, id, args, positional, kwargs, shape)
        index = 0
        args.each_with_index.map do |arg, arg_index|
          if index >= positional.size
            raise ValidationError, "#{component_name} takes at most #{positional.size} positional arguments " \
              "(#{positional.join(', ')}), but component '#{id}' passes #{args.size}."
          end

          if arg.is_a?(Numeric) && !number_slot?(component_name, positional[index])
            moved = false
            if arg_index == args.size - 1
              later = (index + 1...positional.size).select do |i|
                !kwargs.key?(positional[i]) && number_slot?(component_name, positional[i])
              end
              if later.size == 1 && (index...later.first).all? { |i| !shape.required.include?(positional[i]) && shape.enums[positional[i]] }
                index = later.first
                moved = true
              end
            end
            if !moved && !shape.required.include?(positional[index])
              raise ValidationError, "Positional argument #{arg_index + 1} for component '#{component_name}' is a number, " \
                "which is not valid for optional property '#{positional[index]}'."
            end
          end

          pair = [ positional[index], arg ]
          index += 1
          pair
        end
      end

      def number_slot?(component_name, property)
        @schema.accepts_number?(@schema.property_schema(component_name, property))
      end

      def compile_property(component_name, id, property, arg, symbols)
        schema = @schema.property_schema(component_name, property)
        type = @schema.property_type(component_name, property)
        value = compile_value(arg, symbols,
          action: Schema.action_slot?(schema), parent_id: id, parent_property: property,
          component_ref: type == "Child", list_refs: type == "ChildList" && arg.is_a?(Array), slot: schema)

        if schema && binding?(arg, symbols) && !binding_allowed?(arg, schema, symbols)
          raise ValidationError, "Property '#{property}' of component '#{component_name}' does not support " \
            "dynamic data bindings (paths)."
        end
        if schema && value.is_a?(Array) && option_objects?(schema, Set.new)
          value = value.map { |option| option.is_a?(String) ? { "label" => option, "value" => option } : option }
        end
        enum = @schema.component(component_name).enums[property]
        if enum && !value.is_a?(Hash) && !value.is_a?(Array) && !enum.include?(value)
          raise ValidationError, "Value '#{value}' is not a valid enum choice for property '#{property}' of component " \
            "'#{component_name}'. Allowed values are: #{enum.inspect}"
        end
        value
      end

      def resolves_to_path?(node, symbols)
        seen = Set.new
        while node.is_a?(Variable)
          return false unless symbols.key?(node.name) && seen.add?(node.name)

          node = symbols[node.name]
        end
        node.is_a?(Path)
      end

      # Whether a value writes a `$path` outside any call, whose arguments
      # resolve their own.
      def binding?(node, symbols, seen = Set.new)
        case node
        when Path then true
        when Variable
          symbols.key?(node.name) && !seen.include?(node.name) && binding?(symbols[node.name], symbols, seen | [ node.name ])
        when Hash then node.values.any? { |value| binding?(value, symbols, seen) }
        when Array then node.any? { |value| binding?(value, symbols, seen) }
        else false
        end
      end

      def binding_allowed?(node, schema, symbols, seen = Set.new)
        case node
        when Path then schema.nil? || binding_schema?(schema, Set.new)
        when Variable
          return true if seen.include?(node.name) || !symbols.key?(node.name)

          binding_allowed?(symbols[node.name], schema, symbols, seen | [ node.name ])
        when Array
          item = schema.is_a?(Hash) ? @schema.item_schema(schema) : nil
          node.all? { |value| binding_allowed?(value, item, symbols, seen) }
        when Hash
          node.all? do |key, value|
            binding_allowed?(value, schema.is_a?(Hash) ? @schema.property_schema_in(schema, key) : nil, symbols, seen)
          end
        else true
        end
      end

      def binding_schema?(schema, seen)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)

        ref = schema["$ref"]
        return true if ref.is_a?(String) && (ref.include?("DataBinding") || ref.include?("Dynamic"))

        props = schema["properties"]
        direct = [ nil, "object" ].include?(schema["type"]) && props.is_a?(Hash) && props.keys == [ @path_key ] &&
          schema["required"].is_a?(Array) && schema["required"].include?(@path_key)
        direct || Schema.subschemas(schema).any? { |sub| binding_schema?(sub, seen) }
      end

      def option_objects?(schema, seen)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return label_value?(schema["items"], Set.new) if schema.key?("items")

        Schema.subschemas(schema).any? { |sub| option_objects?(sub, seen) }
      end

      def label_value?(schema, seen)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)

        props = schema["properties"]
        return true if props.is_a?(Hash) && props.key?("label") && props.key?("value")

        Schema.subschemas(schema).any? { |sub| label_value?(sub, seen) }
      end

      # A check passes its component's bound value as the checked value; a
      # string where the schema takes no string is the rule's message.
      def compile_check(check, symbols, action: false)
        args = []
        catalog_id = nil
        check.args.each do |arg|
          next args << arg unless arg.is_a?(Hash) && arg.key?("catalogId")

          others = arg.keys - [ "catalogId" ]
          if others.any?
            raise ValidationError, "Unsupported key(s) in check options for '?#{check.name}': #{others.join(', ')}. " \
              "Only 'catalogId' is allowed."
          end
          raise ValidationError, "Check '#{check.name}' catalogId must be a string, got: nil" if arg["catalogId"].nil?
          if catalog_id && catalog_id != arg["catalogId"]
            raise ValidationError, "Check '?#{check.name}' specifies conflicting catalogId values."
          end

          catalog_id = arg["catalogId"]
        end

        schema, written_catalog_id = resolve(:function, check.name, catalog_id, "Check '#{check.name}'", "check function")
        parameters = schema.function_parameters(check.name)
        message = "#{check.name.capitalize} check failed"
        compiled = {}

        injected = parameters.first == "value" && !args.first.is_a?(Path) && @active_value_path
        compiled["value"] = @active_value_path if injected
        args.each_with_index do |arg, i|
          parameter = parameters[i + (injected ? 1 : 0)]
          if parameter.nil?
            message = arg if arg.is_a?(String)
            next
          end

          slot = schema.function_parameter_schema(check.name, parameter)
          if arg.is_a?(String) && slot && %w[integer number boolean].include?(slot["type"])
            message = arg
            break
          end
          next if arg.is_a?(Skipped)

          compiled[parameter] = compile_value(arg, symbols, action: action)
        end

        condition = { @call_key => check.name }
        condition["catalogId"] = written_catalog_id if written_catalog_id
        condition["args"] = compiled
        [ condition, message ]
      end

      # `Event(name, context?, userMessage=, context=)`. Its entries are
      # dynamic values, not actions, so a call among them stays a plain call.
      def compile_event(node, symbols)
        args = node.args
        raise ValidationError, "Event accepts at most 2 positional arguments (name, context), got #{args.size}." if args.size > 2

        node.kwargs.each_key do |key|
          next if EVENT_KEYWORDS.include?(key)

          raise ValidationError, "Argument '#{key}' is not a valid parameter of function 'Event'. " \
            "Function 'Event' accepts parameters: #{EVENT_KEYWORDS.sort.join(', ')}."
        end
        if args.size == 2 && node.kwargs.key?("context")
          raise ValidationError, "Argument 'context' of function 'Event' was provided multiple times."
        end

        event = { "name" => args.empty? ? "" : compile_value(args.first, symbols) }
        if node.kwargs.key?("userMessage")
          unless @v1
            raise ValidationError, "Event userMessage requires protocol v1.0 or later; the target version #{@version} " \
              "has no userMessage field."
          end
          user_message = compile_value(node.kwargs["userMessage"], symbols)
          unless user_message.is_a?(String) || (user_message.is_a?(Hash) && (user_message.key?(@path_key) || user_message.key?(@call_key)))
            raise ValidationError, "Event userMessage must be a string, a $path data binding or a function call."
          end

          event["userMessage"] = user_message
        end

        context = args.size == 2 ? args[1] : node.kwargs.fetch("context", :none)
        return { "event" => event } if context == :none

        compiled = compile_value(context, symbols)
        event["context"] = compiled.is_a?(Hash) ? compiled : Array(compiled).grep(Hash).reduce({}, :merge)
        { "event" => event }
      end

      def ref_type(schema)
        return unless schema.is_a?(Hash)

        ref = schema["$ref"]
        if ref.is_a?(String)
          return "ChildList" if ref.include?("ChildList")
          return "Child" if ref.include?("Child") || ref.include?("ComponentId")
          return "Action" if ref.include?("Action")
        end
        Schema.subschemas(schema).each do |sub|
          found = ref_type(sub)
          return found if found
        end
        nil
      end

      # @param action [Boolean] the value sits in an Action slot
      # @param component_ref [Boolean] an unassigned variable here is a component id
      # @param list_refs [Boolean] the items of a list here are component ids
      # @param slot [Hash, nil] the catalog schema at this position
      def compile_value(value, symbols, action: false, parent_id: nil, parent_property: nil, index: nil,
        component_ref: false, list_refs: false, slot: nil)
        case value
        when Path then { @path_key => value.path }
        when Variable then compile_variable(value, symbols, action: action, component_ref: component_ref,
          list_refs: list_refs, slot: slot)
        when Check then compile_check(value, symbols, action: action).first
        when Call then compile_call(value, symbols, action, parent_id, parent_property, index)
        when Skipped then raise ValidationError, "'_' can only stand in for an argument."
        when Hash
          value.to_h do |key, entry|
            entry_slot = slot && @schema.property_schema_in(slot, key)
            type = ref_type(entry_slot)
            [ key, compile_value(entry, symbols,
              action: action || Schema.action_slot?(entry_slot), component_ref: type == "Child",
              list_refs: type == "ChildList" && entry.is_a?(Array), slot: entry_slot) ]
          end
        when Array
          item_slot = slot && @schema.item_schema(slot)
          item_ref = ref_type(item_slot) == "Child"
          item_action = action || Schema.action_slot?(item_slot)
          value.each_with_index.map do |item, i|
            compile_value(item, symbols, action: item_action, parent_id: parent_id, parent_property: parent_property,
              index: i, component_ref: list_refs || item_ref, slot: item_slot)
          end
        else value
        end
      end

      def compile_variable(variable, symbols, action:, component_ref:, list_refs:, slot:)
        name = variable.name
        unless symbols.key?(name)
          raise UndefinedVariable, "Variable '#{name}' is not assigned in surface." unless component_ref

          return name
        end

        node = symbols[name]
        return component_id(name, node) if node.is_a?(Call) && component?(node.name)
        raise ValidationError, "Variable '#{name}' refers to itself through its own value." unless @resolving.add?(name)

        begin
          compile_value(node, symbols, action: action, component_ref: component_ref, list_refs: list_refs, slot: slot)
        ensure
          @resolving.delete(name)
        end
      end

      def compile_call(node, symbols, action, parent_id, parent_property, index)
        case node.name
        when "_template" then return compile_template(node, symbols, action)
        when "Event" then return compile_event(node, symbols)
        end
        return compile_system_call(node, symbols, action) if node.name.start_with?("@")

        kwargs = node.kwargs.dup
        catalog_id = kwargs.delete("catalogId")
        return hoist(node, symbols, parent_id, parent_property, index) if component?(node.name)

        schema, written_catalog_id = resolve(:function, node.name, catalog_id, "Call '#{node.name}'", "function")
        call = { @call_key => node.name }
        call["catalogId"] = written_catalog_id if written_catalog_id
        call["args"] = compile_call_args(schema, node.name, node.args, kwargs, symbols, action)
        action ? { "functionCall" => call } : call
      end

      def compile_template(node, symbols, action)
        if node.args.size < 2
          raise ParseError, "_template helper requires exactly 2 arguments: path and templateComponent."
        end

        path = compile_value(node.args[0], symbols, action: action)
        unless path.is_a?(Hash) && !path.key?("componentId") && path[@path_key].is_a?(String)
          raise ParseError, "The first argument to _template must be a dynamic data binding path (prefixed by $)."
        end

        { "path" => path[@path_key], "componentId" => compile_value(node.args[1], symbols, action: action, component_ref: true) }
      end

      # An inline component moves out after its parent, as `<parent>_<property>[_<index>]`.
      def hoist(node, symbols, parent_id, parent_property, index)
        inline_id =
          if parent_id && parent_property
            [ parent_id, parent_property, index ].compact.join("_")
          else
            "_inline_#{@inline_counter += 1}"
          end
        id = component_id(inline_id, node)
        raise ValidationError, "Duplicate component ID '#{id}'." unless @used_ids.add?(id)

        outer = @hoisted
        @hoisted = []
        compiled = compile_component(inline_id, node, symbols)
        inner = @hoisted
        @hoisted = outer
        return inline_id unless compiled

        @hoisted.push(compiled, *inner)
        compiled["id"]
      end

      # A system function such as `@index` belongs to the protocol, so it never
      # carries a catalogId, and its empty args are left out.
      def compile_system_call(node, symbols, action)
        kwargs = node.kwargs.dup
        system_function!(node.name, kwargs)
        args = compile_call_args(@schema, node.name, node.args, kwargs, symbols, action)
        call = { @call_key => node.name }
        call["args"] = args unless args.empty?
        action ? { "functionCall" => call } : call
      end

      def system_function!(name, kwargs)
        unless @schema.system_functions.key?(name)
          names = @schema.system_functions.keys.sort.join(", ")
          raise ValidationError, "Unknown system function '#{name}' in A2UI #{@version}. " \
            "System functions: #{names.empty? ? 'none' : names}."
        end
        return unless kwargs.key?("catalogId")

        raise ValidationError, "System function '#{name}' is defined by the protocol, not a catalog, so it takes no catalogId."
      end

      def compile_call_args(schema, name, args, kwargs, symbols, action)
        parameters = schema.function_parameters(name)
        compiled = {}
        args.each_with_index do |arg, i|
          next if i >= parameters.size || arg.is_a?(Skipped)

          value = compile_value(arg, symbols, action: action)
          compiled[parameters[i]] = value unless value.nil?
        end
        kwargs.each do |key, arg|
          unless parameters.include?(key)
            raise ValidationError, "Argument '#{key}' is not a valid parameter of function '#{name}'. " \
              "Function '#{name}' accepts parameters: #{parameters.sort.join(', ')}."
          end
          raise ValidationError, "Argument '#{key}' of function '#{name}' was provided multiple times." if compiled.key?(key)
          next if arg.is_a?(Skipped)

          value = compile_value(arg, symbols, action: action)
          compiled[key] = value unless value.nil?
        end
        compiled
      end

      def compile_extensions(raw, symbols, target)
        v1!("#{target} sets extensions")
        top = resolve_variable(raw, symbols, Set.new)
        raise ValidationError, "#{target} extensions must be a map, got: #{top.inspect}" unless top.is_a?(Hash)

        check_extensions(top, symbols, target)
        compiled = compile_value(raw, symbols)
        compiled.each_key do |key|
          next if key.is_a?(String) && key.match?(EXTENSION_KEY)

          raise ValidationError, "#{target} extension key #{key.inspect} is not a valid UAX 31 identifier."
        end
        compiled
      end

      def resolve_variable(node, symbols, seen)
        while node.is_a?(Variable)
          raise ValidationError, "Variable '#{node.name}' refers to itself." unless seen.add?(node.name)
          raise UndefinedVariable, "Undefined variable '#{node.name}' in #{@version} expression." unless symbols.key?(node.name)

          node = symbols[node.name]
        end
        node
      end

      # Extensions are plain data: no components, events or templates.
      def check_extensions(node, symbols, target)
        node = resolve_variable(node, symbols, Set.new)
        case node
        when Hash then node.each_value { |value| check_extensions(value, symbols, target) }
        when Array then node.each { |value| check_extensions(value, symbols, target) }
        when Call
          catalog_id = node.kwargs["catalogId"]
          raise ValidationError, "#{target} extensions cannot contain component '#{node.name}'." if component?(node.name)
          if %w[Event _template surface deleteSurface].include?(node.name) && catalog_id.nil?
            raise ValidationError, "#{target} extensions cannot contain '#{node.name}()'."
          end

          [ *node.args, *node.kwargs.values ].each { |value| check_extensions(value, symbols, target) }
        end
      end
    end
  end
end
