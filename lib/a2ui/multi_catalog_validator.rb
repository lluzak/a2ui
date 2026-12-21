# frozen_string_literal: true

module A2ui
  # Validates a payload that draws on several catalogs.
  #
  # A component belongs to the catalog its `@catalogId` names, or to its
  # surface's. Each catalog's own validator checks the components that are
  # its own; the component graph is then checked across all of them. A call
  # may name a function of any catalog.
  class MultiCatalogValidator
    COMPONENT_INDEX = %r{((?:\A\d+\.\w+\.|/)components[./])(\d+)}

    # @param catalogs [Array<Catalog>]
    # @raise [CatalogError] when two catalogs share an id
    def initialize(catalogs)
      ids = catalogs.map(&:catalog_id)
      raise CatalogError, "Several catalogs share the id #{ids.detect { |id| ids.count(id) > 1 }.inspect}." if ids.uniq != ids

      @calls = CallChecker.new(catalogs)
      @functions = catalogs.to_h { |catalog| [ catalog.catalog_id, (catalog.catalog_schema["functions"] || {}).keys ] }
      # ponytail: a function two catalogs define is checked as the
      # component's own catalog defines it, whichever the call names.
      @catalogs = catalogs.to_h do |catalog|
        others = (catalogs - [ catalog ]).map { |other| other.catalog_schema["functions"] || {} }.reduce({}, :merge)
        [ catalog.catalog_id, catalog.merge_functions(others) ]
      end
    end

    # @param payload [Array<Hash>, Hash]
    # @param surfaces [Hash{String => String}] the catalog id of each surface
    #   an earlier payload created, when the caller knows it
    # @raise [ValidationError]
    # @return [Array<Hash>]
    def validate!(payload, allow_dangling_references: false, allow_missing_root: false, surfaces: {})
      messages = payload.is_a?(Array) ? payload : [ payload ]
      @calls.check!(messages)
      surfaces = surfaces.dup
      details = messages.each_with_index.flat_map { |message, index| message_details(message, index, surfaces) }
      raise ValidationError.new("A2UI validation failed: #{details.first.message}", details: details) if details.any?

      groups = messages.filter_map { |message| components_of(message)&.last }.reject(&:empty?)
      if groups.any?
        IntegrityChecker.check_components!(groups, reference_fields,
          allow_dangling_references: allow_dangling_references, allow_missing_root: allow_missing_root)
      end
      IntegrityChecker.check_recursion_and_paths!(messages)
      messages
    end

    # @return [Array<ErrorDetail>] empty when the payload is valid
    def validate(payload, **options)
      validate!(payload, **options)
      []
    rescue ValidationError => e
      e.details.any? ? e.details : [ ErrorDetail.new("root", "invalid_value", e.message) ]
    end

    # @return [Boolean]
    def valid?(payload, **options)
      validate(payload, **options).empty?
    end

    private

    def components_of(message)
      return unless message.is_a?(Hash)

      key = Constants::COMPONENT_CARRYING_KEYS.find { |candidate| message[candidate].is_a?(Hash) }
      components = key && message[key]["components"]
      [ key, components.grep(Hash) ] if components.is_a?(Array) && components.all?(Hash)
    end

    def message_details(message, index, surfaces)
      key, components = components_of(message)
      calls = call_details(message, index.to_s)
      return check(default_catalog(message), message, index) + calls unless key

      body = message[key]
      creating = key == Constants::CREATE_SURFACE_KEY
      surfaces[body["surfaceId"]] = body["catalogId"] if creating
      home = body["catalogId"] || surfaces[body["surfaceId"]]
      details = []
      if creating && body["catalogId"].is_a?(String) && !@catalogs.key?(body["catalogId"])
        details << ErrorDetail.new("#{index}.#{key}.catalogId", "invalid_value", unknown_catalog(body["catalogId"]))
      end
      return details + check(@catalogs[home] || @catalogs.values.first, message, index) if components.empty?

      # A surface an earlier reply created has a catalog this payload does not
      # say, so a component of it that names none is found by its name.
      groups = components.each_with_index.group_by do |component, _|
        component["@catalogId"] || home || (owner(component["component"]) unless creating)
      end
      details.concat(groups.flat_map { |catalog_id, members| group_details(catalog_id, members, message, key, index) })
      (details + calls).uniq
    end

    def group_details(catalog_id, members, message, key, index)
      catalog = catalog_id && @catalogs[catalog_id]
      return [ unknown(catalog_id, index, key, members) ] unless catalog

      part = message.merge(key => message[key].merge("components" => members.map(&:first)))
      # The catalog saw only its own components, so their positions are put
      # back to those in the message.
      position = ->(text) { text.sub(COMPONENT_INDEX) { "#{Regexp.last_match(1)}#{members[Regexp.last_match(2).to_i].last}" } }
      check(catalog, part, index).map do |detail|
        ErrorDetail.new(position.call(detail.path), detail.code, position.call(detail.message.to_s))
      end
    end

    # @return [String, nil] the one catalog that defines the component
    def owner(name)
      defining = @catalogs.select { |_, catalog| catalog.component_names.include?(name) }.keys
      defining.first if defining.one?
    end

    # A call that names a catalog must name one that defines the function.
    def call_details(node, path)
      case node
      when Array then node.each_with_index.flat_map { |item, i| call_details(item, "#{path}.#{i}") }
      when Hash
        own = []
        if node["@call"].is_a?(String) && node["catalogId"].is_a?(String)
          functions = @functions[node["catalogId"]]
          if functions.nil?
            own << ErrorDetail.new("#{path}.catalogId", "invalid_value", unknown_catalog(node["catalogId"]))
          elsif !functions.include?(node["@call"])
            own << ErrorDetail.new(path, "invalid_value",
              "Catalog #{node['catalogId'].inspect} does not define function #{node['@call'].inspect}.")
          end
        end
        own + node.flat_map { |key, value| call_details(value, "#{path}.#{key}") }
      else []
      end
    end

    def unknown_catalog(catalog_id)
      "Unknown catalog #{catalog_id.inspect}. Available catalogs: #{@catalogs.keys.join(', ')}."
    end

    # A subset of a surface is checked here; the whole graph is checked after.
    def check(catalog, message, index)
      catalog.validator.validate([ message ], allow_dangling_references: true, allow_missing_root: true).map do |detail|
        ErrorDetail.new(detail.path.sub(/\A0(?=\.|\z)/, index.to_s), detail.code, detail.message)
      end
    end

    def unknown(catalog_id, index, key, members)
      path = "#{index}.#{key}.components.#{members.first.last}"
      return ErrorDetail.new(path, "missing_field", "The component names no @catalogId, and its surface has no catalog.") unless catalog_id

      ErrorDetail.new(path, "invalid_value", unknown_catalog(catalog_id))
    end

    def default_catalog(message)
      call = message.is_a?(Hash) && message.dig("callRendererFunction", "callFunction")
      (call.is_a?(Hash) && @catalogs[call["catalogId"]]) || @catalogs.values.first
    end

    # ponytail: a component name two catalogs define takes the first one's
    # reference properties; key by catalog if they ever differ.
    def reference_fields
      @reference_fields ||= @catalogs.values.reverse.map { |catalog| ComponentReferences.extract_fields(catalog) }.reduce({}, :merge)
    end
  end
end
