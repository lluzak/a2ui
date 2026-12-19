# frozen_string_literal: true

module A2ui
  module Express
    # The system prompt text that teaches a model Express: the grammar rules,
    # positional signatures for every component and function, and the
    # catalogs' instructions and examples written as Express. Ported from
    # upstream's ExpressPromptGenerator.
    #
    # The rules cover only the statements that compile to a message the
    # catalogs' message schema still admits.
    class Prompt
      # Upstream's v1.0 rules, as its golden
      # `conformance/test_data/skills/express_base_rules.txt` has them.
      RULES = <<~'RULES'.chomp.freeze
      # A2UI Express DSL Output Contract

      When your response includes a user interface, output it using A2UI Express. You may include conversational text around A2UI Express blocks, or reply in plain text when no user interface is needed.

      IMPORTANT: You MUST always surround the entire A2UI Express block with the literal sentinel tags `<a2ui>` and `</a2ui>` (always include both the opening and closing tags; do NOT wrap the tags in backticks or replace the opening tag with a markdown code fence such as ```a2ui).

      The host compiler will compile your A2UI Express output into the correct JSON envelopes automatically.

      ## Grammar Rules

      1. Component constructors can be assigned to variables or nested inline inside parent component arguments:
         header = ComponentA(prop1="val1")
         root = ComponentB([header, ComponentC("Click", action=Event("submit"))])

         Keyword arguments (`param=value`) and positional arguments with `_` placeholders are supported. Use `_` (or keyword arguments on component/function calls) to skip optional positional arguments; never pass `null` as a placeholder.

         Variable names MUST start with a letter or underscore, and only contain letters, digits, and underscores.

      2. The interface tree must have a single entry point assigned to the reserved variable 'root'.

      3. Primitives:
         - Strings: Quoted with `"` or `"""`. Support for `\n`, `\t`, `\\`, and `\"` escapes.
           Raw Strings: Prefaced by `r` (e.g., `r"..."` or `r"""..."""`), with no escape processing.
           For code or long multi-line text, write a raw triple-quoted string inline as the argument. Nothing inside it is escaped, and it must never contain `"""` or end with `"` (use a standard `"""..."""` string with `\"` and `\\` escapes instead):
           snippet = ComponentA(r"""if (ok) {
             log("saved\n");
           }""")
         - Numbers: write as integers or decimals, e.g., 42
         - Booleans: write true or false
         - Null values: write null
         - Dates & Times: Values for date-time inputs (e.g. in DateTimeInput) must strictly use RFC 3339 format with a timezone offset (e.g. "2026-03-14T00:00:00Z").

      4. Lists: represent as arrays, e.g., [child1, child2].

      5. Maps: represent as key-value blocks, e.g., {title: "Overview", child: contentCol}. Map keys are always literal strings (dynamic variable resolution is not supported for keys).

      6. Data bindings: prefix absolute paths in the data model with '$', e.g., $/user/firstName.
         Prefix relative list scopes with '$', e.g., $firstName.
         A lone '$' represents an empty relative path which resolves to the root of the current context (e.g. inside a template, representing the entire item itself).

      7. Logic and validation: prefix client check rules with '?', e.g., ?required or ?regex("^[0-9]{5}$"). To specify a custom error message for validation failures, append it as an extra string argument, e.g. ?regex("^[0-9]{5}$", "Postal code must be 5 digits"). Use `_` to skip optional positional arguments before the message (never pass `null`).

      8. Action events: represent server-side actions using the Event helper, `Event(name, context?, userMessage=...)`:
         Event("save_deal", {rep: $/form/rep})
         Event("reply", userMessage="Replying now")
         Event("save_deal", {rep: $/form/rep}, userMessage=$/form/summary)
         The context map is optional. Pass `userMessage=` as a keyword argument (a string, `$path` binding, or function call) to set the message shown on the user's behalf when the event fires.

      9. Nested functions: call client functions directly using catalog signatures, for example myFunction("value").

      10. Data model population: Assign a value directly to an absolute data path (e.g. $/path/to/key = "value") to populate or initialize values inside the shared dataModel. The value can be a primitive, array, or map.

      11. Dynamic list templates: If a component expects a template child list, represent it using the _template helper:
          _template($/path/to/list, itemTemplate)
          And define the template component variable on another line, utilizing relative path references prefixed with $:
          itemTemplate = Image($url)

      12. To delete a user interface surface, output the standalone `deleteSurface(surfaceId)` command (no variable assignment):
          deleteSurface("dashboard-surface-1")

      13. Static properties: Arguments annotated with '(static)' in the signatures below MUST be defined as literal values or arrays inline. You CANNOT use a dynamic data binding path (prefixed by $) for these arguments.

      14. Required actions: Parameters named 'action' (or annotated in component signatures) are strictly required. You must pass a valid Event (e.g. Event("click")) or function call. If no specific action is described in the user request, you must provide a dummy click event like Event("click") instead of passing null or omitting the parameter.

      15. Surface targeting: Output `surface(surfaceId)` to target a surface. A scope that defines `root` creates a new surface; to update an existing surface (including `root`), pass `update=true`:
          surface("dashboard-surface-1")
          root = ComponentA(...)
          # Update an existing surface:
          surface("dashboard-surface-1", update=true)
          root = ...
      RULES

      ROOT_EXAMPLE = "root = ComponentA(...)"
      COMMON_INTRO = "Properties shared across components (listed in component signatures below when supported; component-specific notes override these):"
      EVENT_RULE_PRE_V1 = "Action events: represent server-side actions using the Event helper:\n" \
        'Event("save_deal", {rep: $/form/rep})'
      CREATE_SURFACE_RULE = "Surface targeting: Output `surface(surfaceId)` to target a surface. " \
        "A scope that defines `root` creates a new surface:\n" \
        "surface(\"dashboard-surface-1\")\nroot = ComponentA(...)"
      UPDATE_SURFACE_RULE = "Surface targeting: Output `surface(surfaceId, update=true)` to update an existing surface " \
        "(including `root`), or `surface(surfaceId)` when updating components without defining `root`:\n" \
        'surface("dashboard-surface-1", update=true)'
      DATA_SURFACE_RULE = "Surface targeting: Output `surface(surfaceId)` to specify or target a user interface surface:\n" \
        'surface("dashboard-surface-1")'

      # @param catalogs [Catalog, Array<Catalog>]
      # @raise [CatalogError] for catalogs Express cannot work across
      def initialize(catalogs)
        @schemas = Schema.all(catalogs)
        @schema = @schemas.values.first
        @v1 = @schema.v1?
        @allowed = @schema.catalog.validator.message_definitions.keys
        @decompiler = Decompiler.new(@schemas.values.map(&:catalog))
      end

      # @return [String] the grammar rules and the protocol's system functions
      def rules
        contract, bodies = RULES.split("## Grammar Rules\n\n", 2)
        bodies = bodies.split(/\n\n(?=\d+\. )/).map do |numbered|
          prefix = numbered[/\A\d+\. /]
          numbered.delete_prefix(prefix).gsub(/\n {#{prefix.length}}/, "\n")
        end
        bodies[7] = EVENT_RULE_PRE_V1 unless @v1

        selected = select_rules(bodies)
        selected.concat(multi_catalog_rules) if @schemas.size > 1 && (components? || allows?("updateDataModel"))
        text = "#{contract}## Grammar Rules\n\n#{number(selected)}"
        root = root_example_component
        text = text.sub(ROOT_EXAMPLE, "root = #{root}(...)") if root
        system = components? ? system_functions : ""
        system.empty? ? text : "#{text}\n\n#{system}"
      end

      # @return [String] the component and function signatures, by catalog
      def signatures
        each_catalog { catalog_signatures }
      end

      # @return [String] the catalogs' instructions, with any JSON example in
      #   them written as Express
      def instructions
        each_catalog do
          @schema.catalog.instructions.gsub(/```json\s*\n(.*?)\n```/m) do
            express = decompile_json(Regexp.last_match(1), @schema.catalog_id)
            express ? "```\n#{express}\n```" : Regexp.last_match(0)
          end
        end
      end

      # @return [String] the catalogs' examples, written as Express
      def examples(validate: false)
        @schemas.values.flat_map do |schema|
          schema.catalog.load_examples(validate: validate).scan(/---BEGIN ([^\n]+)---\n(.*?)\n---END \1---/m).map do |label, json|
            decompile_json(json, schema.catalog_id) || "---BEGIN #{label}---\n#{json}\n---END #{label}---"
          end
        end.join("\n\n")
      end

      # Functions the agent may call on its own, as a standalone statement.
      def callable_functions
        return [] unless @v1

        @callable_functions ||= @schemas.values.flat_map do |schema|
          schema.catalog.catalog_schema.fetch("functions", {}).filter_map do |name, definition|
            name if Constants::AGENT_CALLERS.include?(definition["allowedCallers"]) && !definition["requiresUserActivation"]
          end
        end.uniq
      end

      private

      # Runs the block for each catalog, under a heading when there are several.
      def each_catalog
        outer = @schema
        @schemas.values.filter_map do |schema|
          @schema = schema
          text = yield
          next if text.empty?

          @schemas.size > 1 ? "# Catalog `#{schema.catalog_id}`\n\n#{text}" : text
        end.join("\n\n")
      ensure
        @schema = outer
      end

      def catalog_signatures
        common, components = component_signatures
        common_block = common.empty? ? "" : "## Common Component Properties\n\n#{COMMON_INTRO}\n#{common.join("\n")}\n\n"

        "#{common_block}## Positional Component Signatures\n\nUse these exact positional signatures to instantiate " \
          "components. Do not output property keys:\n#{components}\n\n## Positional Function Signatures\n\nUse these " \
          "exact positional signatures to instantiate check rules or logic functions:\n" \
          "#{function_signatures(@schema.functions.keys.sort)}"
      end

      def allows?(*messages)
        @allowed.intersect?(messages)
      end

      def components?
        allows?("createSurface", "updateComponents")
      end

      # The rules for the statements the allowed messages compile from. By
      # position: 0 components, 1 root, 2..5 values, 6..8 calls, 9 data,
      # 10 templates, 11 deletion, 12..13 arguments, 14 surface.
      def select_rules(bodies)
        creates = allows?("createSurface")
        updates = allows?("updateComponents")
        data = allows?("updateDataModel")
        callable = allows?("callRendererFunction") ? callable_functions : []

        selected = []
        selected << bodies[0] if components?
        selected << bodies[1] if creates
        selected.concat(bodies[2..5])
        selected.concat(bodies[6..8]) if components?
        selected << bodies[9] if data
        selected << bodies[10] if components?
        selected << bodies[11] if allows?("deleteSurface")
        selected << call_rule(callable) if callable.any?
        selected.concat(bodies[12..13]) if components?
        if creates && updates then selected << bodies[14]
        elsif creates then selected << CREATE_SURFACE_RULE
        elsif updates then selected << UPDATE_SURFACE_RULE
        elsif data then selected << DATA_SURFACE_RULE
        end
        selected
      end

      # Numbers the rules, keeping each one's continuation lines under its
      # first character.
      def number(bodies)
        bodies.each_with_index.map do |body, index|
          prefix = "#{index + 1}. "
          prefix + body.gsub(/\n(?!\n)/, "\n#{' ' * prefix.length}")
        end.join("\n\n")
      end

      def decompile_json(json, catalog_id)
        payload = JSON.parse(json.strip)
        payload = payload["messages"] if payload.is_a?(Hash) && payload.key?("messages")
        payload = [ payload ] if payload.is_a?(Hash)
        return unless payload.is_a?(Array) && payload.any? && payload.all?(Hash)

        "<a2ui>\n#{@decompiler.decompile(payload, catalog_id: catalog_id)}\n</a2ui>"
      rescue JSON::ParserError, Error
        nil
      end

      def call_rule(names)
        "To have the renderer run a function right away, output the call as a standalone command (no variable " \
          "assignment):\n#{names.first}(...)\nOnly these functions can be called this way: " \
          "#{names.map { |name| "`#{name}`" }.join(', ')}."
      end

      # How to say which catalog a name comes from, and which names need it.
      def multi_catalog_rules
        ids = @schemas.keys
        example = ids.last
        shared = { "Component" => :components, "Function" => :functions }.flat_map do |label, kind|
          @schemas.values.flat_map { |schema| schema.public_send(kind).keys }.uniq.sort.filter_map do |name|
            defining = ids.select { |id| @schemas[id].public_send(kind).key?(name) }
            "- #{label} `#{name}`: #{defining.map { |id| "`#{id}`" }.join(', ')}" if defining.size > 1
          end
        end
        naming = "When several catalogs define the same component or function name, you MUST say which one you mean: " \
          "add a `catalogId` keyword argument to the component or function call, or a `{catalogId: ...}` argument to " \
          "a check. Do not add `catalogId` to any other name:\n" \
          "widget = ComponentName(..., catalogId=\"#{example}\")\n" \
          "action = functionName(..., catalogId=\"#{example}\")\n" \
          "?checkName(..., {catalogId: \"#{example}\"})"
        naming += "\n\nThese names are defined in several catalogs and need a `catalogId`:\n#{shared.join("\n")}" if shared.any?

        [ "Several component catalogs are active. Each is identified by its catalog ID, and the signatures below are " \
          "grouped by catalog: #{ids.map { |id| "`#{id}`" }.join(', ')}. A surface has no catalog of its own: do not " \
          "name a catalog on a `surface` line. Each component and function call, including checks, actions, nested " \
          "function calls and inline child components, is found by its name in whichever catalog defines it.", naming ]
      end

      # The first component holding a single child, as a card does, so the
      # example never names a component the model cannot use.
      def root_example_component
        @schemas.each_value do |schema|
          found = schema.components.keys.find do |name|
            schema.component(name).properties.any? { |p| schema.property_type(name, p) == "Child" }
          end
          return found if found
        end
        @schemas.values.filter_map { |schema| schema.components.keys.first }.first
      end

      def system_functions
        names = @schema.system_functions.keys.sort
        return "" if names.empty?

        "## System Functions\n\nThese functions are defined by the A2UI protocol, not by a catalog. Call them by " \
          "their `@` name, like any function, and never add a `catalogId` to them:\n#{function_signatures(names)}"
      end

      def function_signatures(names)
        names.map do |name|
          schema = @schema.functions[name] || @schema.system_functions[name]
          required = @schema.function_required(name)
          parameters = @schema.function_parameters(name)
          lines = [ "• #{name}(#{parameters.map { |p| required.include?(p) ? p : "#{p}?" }.join(', ')})" ]
          lines << "  - Description: #{schema['description'].gsub("\n", "\n    ")}" if schema["description"]
          parameters.each do |parameter|
            description = @schema.function_parameter_schema(name, parameter)&.dig("description")
            lines << "  - #{parameter}: #{description}" if description
          end
          lines.join("\n")
        end.join("\n")
      end

      # A property note every strict majority of components shares goes in
      # a common section once, unless a component declares the property
      # without a note.
      def component_signatures
        entries = @schema.components.keys.sort.map { |name| component_entry(name) }
        undocumented = entries.flat_map { |entry| entry[:undocumented] }
        counts = entries.flat_map { |entry| entry[:details] }.tally
        common = counts.select { |(property, _), count| count * 2 > entries.size && !undocumented.include?(property) }
          .keys.sort.to_h
        common = {} if entries.size < 2

        signatures = entries.map do |entry|
          lines = [ "• #{entry[:name]}(#{entry[:arguments].join(', ')})" ]
          lines << "  - Description: #{entry[:description].gsub("\n", "\n    ")}" if entry[:description]
          entry[:details].each { |property, detail| lines << detail unless common[property] == detail }
          lines.join("\n")
        end
        [ common.values, signatures.join("\n") ]
      end

      def component_entry(name)
        shape = @schema.component(name)
        details = []
        undocumented = []
        arguments = shape.properties.map do |property|
          schema = @schema.property_schema(name, property)
          detail = property_detail(property, schema)
          detail ? details << [ property, detail ] : undocumented << property
          argument_label(property, shape.required.include?(property), schema)
        end
        { name: name, description: @schema.components[name]["description"], arguments: arguments, details: details,
          undocumented: undocumented }
      end

      def argument_label(property, required, schema)
        label = required ? property : "#{property}?"
        return "#{label} (component ID)" if schema.is_a?(Hash) && schema["$ref"].to_s.include?("ComponentId")

        binding?(schema) ? label : "#{label} (static)"
      end

      def property_detail(property, schema)
        return unless schema.is_a?(Hash)

        enum = find_enum(schema, Set.new)
        parts = [ schema["description"], ("Must be one of: #{enum.map { |v| "'#{v}'" }.join(', ')}" if enum) ].compact
        detail = "  - #{property}: #{parts.join(' ')}" unless parts.empty?
        return detail if enum

        kind, keys = structured(schema, Set.new)
        return detail unless kind

        lines = keys.map { |key, sub| "    * #{key}#{" - #{sub['description']}" if sub.is_a?(Hash) && sub['description']}" }.join("\n")
        label = kind == :object ? "Map" : "List of maps"
        detail ? "#{detail}\n    #{label} keys:\n#{lines}" : "  - #{property}: #{label} with keys:\n#{lines}"
      end

      def find_enum(schema, seen)
        return unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return schema["enum"].map(&:to_s) if schema["enum"].is_a?(Array)

        Schema.subschemas(schema).each do |sub|
          found = find_enum(sub, seen)
          return found if found
        end
        nil
      end

      def binding?(schema, seen = Set.new)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return true if schema["$ref"].is_a?(String) && schema["$ref"].match?(/DataBinding|Dynamic|ChildList/)
        return true if binding_shape?(schema)

        Schema.subschemas(schema).any? { |sub| binding?(sub, seen) }
      end

      def binding_shape?(schema)
        return false unless [ nil, "object" ].include?(schema["type"])

        keys = schema["properties"].is_a?(Hash) ? schema["properties"].keys.to_set : nil
        required = schema["required"]
        return false unless keys && required.is_a?(Array)

        path_key = @schema.specification.path_key
        (keys == Set[path_key] && required.include?(path_key)) ||
          (keys == Set["componentId", "path"] && (%w[componentId path] - required).empty?)
      end

      # Whether a property is a map or a list of maps, and its keys. Protocol
      # shapes (bindings, calls, actions, common types) are not.
      def structured(schema, seen)
        return unless schema.is_a?(Hash) && !seen.include?(schema.object_id) && !envelope?(schema, Set.new)

        if schema["allOf"].is_a?(Array)
          properties = object_properties(schema, Set.new)
          return [ :object, properties ] if properties
        end
        seen.add(schema.object_id)
        props = schema["properties"]
        return [ :object, props ] if [ nil, "object" ].include?(schema["type"]) && props.is_a?(Hash) && props.any?
        if schema["type"] == "array" && schema["items"].is_a?(Hash) && (items = object_properties(schema["items"], Set.new))
          return [ :array, items ]
        end

        Schema.subschemas(schema).each do |sub|
          found = structured(sub, seen)
          return found if found
        end
        nil
      ensure
        seen.delete(schema.object_id) if schema.is_a?(Hash)
      end

      def object_properties(schema, seen)
        return unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return if envelope?(schema, Set.new)

        if schema["allOf"].is_a?(Array)
          merged = schema["allOf"].map { |sub| object_properties(sub, seen) || {} }.reduce({}, :merge)
          merged = merged.merge(schema["properties"]) if schema["properties"].is_a?(Hash)
          return merged if merged.any?
        end
        props = schema["properties"]
        return props if [ nil, "object" ].include?(schema["type"]) && props.is_a?(Hash) && props.any?

        %w[oneOf anyOf].flat_map { |key| schema[key].is_a?(Array) ? schema[key] : [] }.each do |sub|
          found = object_properties(sub, seen)
          return found if found
        end
        nil
      ensure
        seen.delete(schema.object_id) if schema.is_a?(Hash)
      end

      def envelope?(schema, seen)
        return false unless schema.is_a?(Hash)
        return true if Schema.common_def_name(schema["$ref"])
        return false unless seen.add?(schema.object_id)
        return true if schema["allOf"].is_a?(Array) && schema["allOf"].any? { |sub| envelope?(sub, seen) }

        wire_properties?(schema)
      end

      def wire_properties?(schema)
        props = schema["properties"]
        required = schema["required"]
        return false unless props.is_a?(Hash) && required.is_a?(Array)

        keys = props.keys
        return true if binding_shape?(schema)
        call_key = @schema.specification.call_key
        return true if keys.include?(call_key) && required.include?(call_key)

        [ [ "event" ], [ "functionCall" ] ].include?(keys) && required.include?(keys.first) &&
          props[keys.first].is_a?(Hash) && (props[keys.first].key?("$ref") || props[keys.first]["type"] == "object" ||
            props[keys.first]["properties"].is_a?(Hash) || Schema::COMBINATORS.any? { |k| props[keys.first].key?(k) })
      end
    end
  end
end
