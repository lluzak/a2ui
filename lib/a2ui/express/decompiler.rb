# frozen_string_literal: true

module A2ui
  module Express
    # Writes messages back into Express, so a prompt example authored as
    # messages reaches the model in the notation it is asked to write. The
    # output recompiles to the same messages. Ported from upstream's
    # ExpressDecompiler.
    #
    # With several catalogs a component or call is written with a catalogId
    # only when its name alone would not find its catalog.
    class Decompiler
      DEFAULT_SURFACE_ID = Compiler::DEFAULT_SURFACE_ID
      RESERVED = %w[_ true false null].freeze
      SURFACE_OPERATIONS = %w[createSurface updateComponents updateDataModel deleteSurface].freeze

      # @param catalogs [Catalog, Array<Catalog>]
      def initialize(catalogs)
        @schemas = Schema.all(catalogs)
        @sole = @schemas.keys.first if @schemas.one?
        first = @schemas.values.first
        @v1 = first.v1?
        @path_key = first.specification.path_key
        @call_key = first.specification.call_key
      end

      # @param messages [Array<Hash>]
      # @param catalog_id [String, nil] the catalog of a surface that names
      #   none, when there are several
      # @return [String] Express statements, without the sentinel tags
      # @raise [ValidationError] for a component, function or catalog the
      #   catalogs do not declare
      def decompile(messages, catalog_id: nil)
        calls = 0
        @created = {}
        @default = catalog_id
        coalesce(messages).each_with_index.filter_map do |message, index|
          if message.key?("callRendererFunction")
            decompile_renderer_call(message["callRendererFunction"], calls += 1)
          else
            decompile_surface(message, first: index.zero?)
          end
        end.reject(&:empty?).join("\n")
      end

      private

      # Folds the updateComponents and root updateDataModel that follow a
      # createSurface into it, as the compiler writes one surface block back.
      def coalesce(messages)
        result = []
        open = {}
        messages.each do |original|
          operation = SURFACE_OPERATIONS.find { |key| original[key].is_a?(Hash) }
          unless operation
            open.clear
            result << original
            next
          end

          body = original[operation].dup
          message = original.merge(operation => body)
          id = body["surfaceId"]
          if operation == "createSurface"
            open[id] = message
            result << message
            next
          end

          if (create = open[id]&.fetch("createSurface"))
            if operation == "updateComponents" && !create.key?("components")
              create["components"] = body["components"] || []
              next
            elsif operation == "updateDataModel" && [ nil, "", "/" ].include?(body["path"]) && body["value"].is_a?(Hash)
              create["dataModel"] = body["value"]
              next
            elsif operation == "updateDataModel" && !create.key?("components") && (data = fold(create["dataModel"], body))
              create["dataModel"] = data
              next
            end
          end
          open.delete(id)
          result << message
        end
        result
      end

      # A value written at a path before the surface has components is part of
      # its initial data. Returns nil when the path runs through a non-map.
      def fold(data, body)
        keys = body["path"].to_s.delete_prefix("/").split("/").map { |key| key.gsub("~1", "/").gsub("~0", "~") }
        return if keys.empty? || !body.key?("value")

        root = JSON.parse(JSON.generate(data || {}))
        *parents, leaf = keys
        node = parents.reduce(root) do |current, key|
          return unless current.is_a?(Hash)

          current[key] = {} unless current.key?(key)
          current[key]
        end
        return unless node.is_a?(Hash)

        node[leaf] = body["value"]
        root
      end

      def decompile_surface(message, first:)
        if (delete = message["deleteSurface"])
          return "deleteSurface(#{string(delete['surfaceId'].to_s)})"
        end
        return decompile_update(message, first: first) unless message.key?("createSurface")

        body = message["createSurface"]
        surface_id = body["surfaceId"].to_s.empty? ? DEFAULT_SURFACE_ID : body["surfaceId"]
        @surface_catalog = @created[surface_id] = surface_catalog(body["catalogId"])
        send_data_model = body["sendDataModel"]
        extensions = body.dig("metadata", "extensions") if @v1 && body["metadata"].is_a?(Hash)
        extensions = nil unless extensions.is_a?(Hash)

        lines = []
        unless first && surface_id == DEFAULT_SURFACE_ID && send_data_model.nil? && extensions.nil?
          args = [ string(surface_id) ]
          args << "sendDataModel=#{send_data_model ? 'true' : 'false'}" unless send_data_model.nil?
          args << "extensions=#{value(extensions, {})}" if extensions
          lines << "surface(#{args.join(', ')})"
        end
        data = body["dataModel"]
        if data.is_a?(Hash) && data.any?
          flatten(data).sort_by(&:first).each { |path, leaf| lines << "$#{path} = #{value(leaf, {})}" }
        end
        lines.concat(decompile_components(body["components"] || []))
        lines.join("\n")
      end

      def decompile_update(message, first:)
        operation = message.key?("updateComponents") ? "updateComponents" : "updateDataModel"
        body = message[operation]
        surface_id = body["surfaceId"].to_s.empty? ? DEFAULT_SURFACE_ID : body["surfaceId"]
        @surface_catalog = surface_catalog(@created[surface_id])
        components = operation == "updateComponents" ? body["components"] || [] : []
        root = components.any? { |c| c.is_a?(Hash) && c["id"] == "root" }

        lines = []
        lines << "surface(#{string(surface_id)}#{', update=true' if root})" if root || !(first && surface_id == DEFAULT_SURFACE_ID)
        if operation == "updateComponents"
          lines.concat(decompile_components(components))
        else
          lines << "#{path(body['path'] || '/')} = #{value(body['value'], {})}"
        end
        lines.join("\n")
      end

      def decompile_renderer_call(body, index)
        @surface_catalog = @sole
        call = decompile_call(body["callFunction"].is_a?(Hash) ? body["callFunction"] : {}, {})
        id = body["functionCallId"]
        return call if id.nil? || id == "call_#{index}"

        "#{call[0...-1]}#{', ' unless call.end_with?('()')}functionCallId=#{string(id)})"
      end

      def decompile_components(components)
        ids = components.map { |c| c["id"] }
        if @v1 && (bad = ids.find { |id| !id.is_a?(String) || !id.match?(/\A#{Parser::IDENTIFIER}\z/o) })
          raise ValidationError, "Component id '#{bad}' must be a valid UAX #31 identifier."
        end

        names = variable_names(ids)
        components.map { |component| decompile_component(component, names) }
      end

      def decompile_component(component, names)
        name = component["component"]
        schema, catalog_id = resolve(:component, name, component_catalog_id(component), "component")
        shape = schema.component(name)
        custom = shape.custom_envelope
        checks = envelope(component, "checks", custom) || []
        standard_checks = shape.checkable && !custom.include?("checks")

        args = []
        shape.properties.each_with_index do |property, index|
          if property == "checks" && standard_checks
            args << (checks.empty? ? "_" : decompile_checks(checks, component, names))
          elsif component.key?(property)
            reference = reference?(schema.property_schema(name, property))
            args << value(component[property], names, reference: reference)
          elsif shape.properties[(index + 1)..].any? { |later| (later != "checks" || !standard_checks) && component.key?(later) }
            args << "_"
          end
        end
        args.pop while args.last == "_"
        args << decompile_checks(checks, component, names) if shape.checkable && custom.include?("checks") && checks.any?

        id = component["id"]
        args << "catalogId=#{string(catalog_id)}" if catalog_id
        args << "id=#{string(id)}" if names[id] != id
        metadata = envelope(component, "metadata", custom) if @v1
        args << "extensions=#{value(metadata['extensions'], names)}" if metadata.is_a?(Hash) && metadata["extensions"].is_a?(Hash)

        "#{names[id]} = #{name}(#{args.join(', ')})"
      end

      # From v1.0 the `@` key wins; the bare key is a legacy spelling unless
      # the component declares it as its own property.
      def envelope(component, name, custom)
        return component[name] unless @v1
        return component["@#{name}"] if component.key?("@#{name}")

        component[name] unless custom.include?(name)
      end

      # The catalog a surface's components belong to unless they name one.
      def surface_catalog(catalog_id)
        return catalog_id || @default unless @sole

        schema_for(catalog_id) if catalog_id
        @sole
      end

      def schema_for(catalog_id)
        @schemas.fetch(catalog_id) do
          raise ValidationError, "Unknown catalog '#{catalog_id}'. Available catalogs: #{@schemas.keys}"
        end
      end

      # @return [Array(Schema, String)] the catalog that defines the name, and
      #   the catalogId to write when the name alone would not find it
      def resolve(kind, name, catalog_id, label)
        actual = catalog_id || @surface_catalog
        raise ValidationError, "#{label.capitalize} '#{name}' names no catalogId, and its surface has no catalog." unless actual

        schema = schema_for(actual)
        defined = ->(candidate) { (kind == :component ? candidate.components : candidate.functions).key?(name) }
        raise ValidationError, "Unknown #{label} '#{name}' not defined in catalog '#{actual}'." unless defined.call(schema)
        return [ schema, nil ] if @sole

        found = @schemas.select { |_, candidate| defined.call(candidate) }.keys
        [ schema, (actual unless found == [ actual ]) ]
      end

      # From v1.0 the override is `@catalogId`. A bare `catalogId` is the
      # legacy spelling, unless the component declares it as a property.
      def component_catalog_id(component)
        return (component["catalogId"] if component["catalogId"].is_a?(String)) unless @v1

        if component.key?("@catalogId")
          override = component["@catalogId"]
          return override if override.is_a?(String) && !override.empty?

          raise ValidationError, "Component '#{component['id']}' has an invalid '@catalogId': #{override.inspect}."
        end

        legacy = component["catalogId"]
        return unless legacy.is_a?(String)

        name = component["component"]
        home = @schemas[@surface_catalog]
        declaring = home&.components&.key?(name) ? [ home ] : @schemas.values.select { |schema| schema.components.key?(name) }
        legacy unless declaring.any? && declaring.all? { |schema| schema.component(name).custom_envelope.include?("catalogId") }
      end

      def decompile_checks(checks, component, names)
        written = checks.map { |rule| decompile_check(rule, component, names) }
        written.one? ? written.first : "[#{written.join(', ')}]"
      end

      # The compiler passes the component's own binding as a check's first
      # `value`, so that argument is left out when it is that binding.
      def decompile_check(rule, component, names)
        rule = { "condition" => rule } if !rule.key?("condition") && rule.key?(@call_key)
        condition = rule["condition"]
        unless condition.is_a?(Hash) && condition[@call_key].is_a?(String)
          raise ValidationError, "Express cannot write a check whose condition is not a function call: #{condition.inspect}"
        end

        name = condition[@call_key]
        schema, catalog_id = resolve(:function, name, condition["catalogId"], "check function")
        parameters = schema.function_parameters(name)
        args = condition["args"] || {}
        bound = component["value"]
        skip = parameters.first == "value" && bound.is_a?(Hash) && bound.key?(@path_key) && args["value"] == bound
        written = parameters.drop(skip ? 1 : 0).map { |p| args.key?(p) ? value(args[p], names) : "_" }

        message = rule["message"].to_s
        if message.empty? || message == "#{name.capitalize} check failed"
          written.pop while written.last == "_"
        else
          written << string(message)
        end
        written << "{catalogId: #{string(catalog_id)}}" if catalog_id
        written.empty? ? "?#{name}" : "?#{name}(#{written.join(', ')})"
      end

      def decompile_call(call, names)
        name = call[@call_key].to_s
        if name.start_with?("@")
          schema = @schemas.values.first
          raise ValidationError, "Unknown system function '#{name}'." unless schema.system_functions.key?(name)
          raise ValidationError, "System function '#{name}' is defined by the protocol, not a catalog, so it takes no catalogId." if call.key?("catalogId")
        else
          schema, catalog_id = resolve(:function, name, call["catalogId"], "function")
        end

        args = call["args"] || {}
        written = schema.function_parameters(name).each_with_index.map do |parameter, index|
          present, arg = args.is_a?(Hash) ? [ args.key?(parameter), args[parameter] ] : [ index < args.size, args[index] ]
          present ? value(arg, names) : "_"
        end
        written.pop while written.last == "_"
        written << "catalogId=#{string(catalog_id)}" if catalog_id
        "#{name}(#{written.join(', ')})"
      end

      # Before v1.0 a `call` key names a function only beside `args` or
      # `catalogId`; alone it is data.
      def call?(node)
        return node[@call_key].is_a?(String) if @v1

        node["call"].is_a?(String) && (node.key?("args") || node.key?("catalogId"))
      end

      def value(node, names, reference: false)
        case node
        when Hash then hash_value(node, names, reference)
        when Array then "[#{node.map { |item| value(item, names, reference: reference) }.join(', ')}]"
        when String then reference ? component_reference(node, names) : string(node)
        when true, false then node.to_s
        when Integer then node.to_s
        when Float then number(node)
        when nil then "null"
        else node.to_s
        end
      end

      # A binding is an object whose only key is `@path`; anything else that
      # is not a template, Event or call is a map literal.
      def hash_value(node, names, reference)
        return "_template(#{path(node['path'])}, #{component_reference(node['componentId'], names)})" if node.key?("componentId") && node.key?("path")
        return path(node[@path_key]) if node[@path_key].is_a?(String) && node.size == 1
        return event(node["event"], names) if node["event"].is_a?(Hash)
        return decompile_call(node["functionCall"], names) if node["functionCall"].is_a?(Hash)
        return decompile_call(node, names) if call?(node)

        entries = node.map do |key, item|
          "#{map_key(key)}: #{value(item, names, reference: reference || %w[child componentId].include?(key))}"
        end
        "{#{entries.join(', ')}}"
      end

      def event(event, names)
        args = [ string(event["name"].to_s) ]
        if event.key?("context")
          context = (event["context"] || {}).map { |key, item| "#{map_key(key)}: #{value(item, names)}" }
          args << "{#{context.join(', ')}}"
        end
        args << "userMessage=#{value(event['userMessage'], names)}" unless !@v1 || event["userMessage"].nil?
        "Event(#{args.join(', ')})"
      end

      def component_reference(id, names)
        return string(id.to_s) unless id.is_a?(String)
        return names[id] if names.key?(id)
        return id if variable?(id) && !names.value?(id)

        string(id)
      end

      def reference?(schema, seen = Set.new)
        return false unless schema.is_a?(Hash) && seen.add?(schema.object_id)
        return true if schema["$ref"].is_a?(String) && schema["$ref"].match?(/ComponentId|Child/)
        return true if Schema.subschemas(schema).any? { |sub| reference?(sub, seen) }

        schema["type"] == "array" && reference?(schema["items"], seen)
      end

      def variable?(name)
        name.match?(/\A#{Parser::IDENTIFIER}\z/o) && !RESERVED.include?(name)
      end

      # An id that is a reserved word is written under a derived name, with
      # `id=` so it compiles back to that id.
      def variable_names(ids)
        names = ids.select { |id| variable?(id) }.to_h { |id| [ id, id ] }
        taken = names.values.to_set
        ids.each do |id|
          next if names.key?(id)

          base = id.gsub(/[^\p{XID_Continue}]/, "_")
          base = "_#{base}" until variable?(base)
          name = base
          suffix = 1
          name = "#{base}_#{suffix += 1}" while taken.include?(name)
          names[id] = name
          taken << name
        end
        names
      end

      def flatten(data, prefix = "")
        return [ [ prefix, data ] ] unless data.is_a?(Hash) && !data.empty?

        data.flat_map { |key, item| flatten(item, "#{prefix}/#{key}") }
      end

      def path(pointer)
        "$#{pointer}"
      end

      def map_key(key)
        variable?(key) ? key : string(key)
      end

      # Multi-line text is written raw so code reads as written, unless a raw
      # string could not hold it.
      def string(text)
        if text.match?(/[\r\n]/)
          return %(r"""#{text}""") unless text.include?('"""') || text.end_with?('"')

          return %("""#{text.gsub('\\', '\\\\\\\\').gsub(/"(?="|\z)/, '\\"')}""")
        end
        return %(r"#{text}") if text.include?("\\") && !text.include?("\t") && !text.include?('"')

        %("#{text.gsub('\\', '\\\\\\\\').gsub('"', '\\"').gsub("\t", '\\t')}")
      end

      # As ECMAScript's Number#toString writes it, keeping `.0` on an
      # integral double so it reads back as one.
      def number(float)
        raise ValidationError, "The number #{float} has no Express notation." unless float.finite?

        digits, exponent = shortest_digits(float.abs)
        k = digits.length
        text =
          if k <= exponent && exponent <= 21 then "#{digits}#{'0' * (exponent - k)}.0"
          elsif exponent.positive? && exponent <= 21 then "#{digits[0, exponent]}.#{digits[exponent..]}"
          elsif exponent > -6 && exponent <= 0 then "0.#{'0' * -exponent}#{digits}"
          else
            fraction = k > 1 ? ".#{digits[1..]}" : ""
            "#{digits[0]}#{fraction}e#{format('%+d', exponent - 1)}"
          end
        float.negative? || (float.zero? && 1.0 / float < 0) ? "-#{text}" : text
      end

      # Float#to_s is already the shortest round-tripping form; this splits it
      # into digits and an exponent n with value = 0.digits * 10**n.
      def shortest_digits(float)
        mantissa, exp = float.to_s.split("e")
        whole, fraction = mantissa.split(".")
        raw = "#{whole}#{fraction}"
        digits = raw.sub(/\A0+/, "")
        return [ "0", 1 ] if digits.empty?

        [ digits.sub(/0+\z/, ""), exp.to_i + whole.length - (raw.length - digits.length) ]
      end
    end
  end
end
