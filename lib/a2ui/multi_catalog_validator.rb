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
    def initialize(catalogs)
      # ponytail: a function two catalogs define is checked as the
      # component's own catalog defines it, whichever the call names.
      @catalogs = catalogs.to_h do |catalog|
        others = (catalogs - [ catalog ]).map { |other| other.catalog_schema["functions"] || {} }.reduce({}, :merge)
        [ catalog.catalog_id, catalog.merge_functions(others) ]
      end
    end

    # @param payload [Array<Hash>, Hash]
    # @raise [ValidationError]
    # @return [Array<Hash>]
    def validate!(payload, allow_dangling_references: false, allow_missing_root: false)
      messages = payload.is_a?(Array) ? payload : [ payload ]
      surfaces = {}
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
      return check(default_catalog(message), message, index) unless key

      body = message[key]
      surfaces[body["surfaceId"]] = body["catalogId"] if key == Constants::CREATE_SURFACE_KEY
      home = body["catalogId"] || surfaces[body["surfaceId"]]

      components.each_with_index.group_by { |component, _| component["@catalogId"] || home }.flat_map do |catalog_id, members|
        catalog = catalog_id && @catalogs[catalog_id]
        next [ unknown(catalog_id, index, key, members) ] unless catalog

        part = message.merge(key => body.merge("components" => members.map(&:first)))
        # The catalog saw only its own components, so their positions are
        # put back to those in the message.
        position = ->(text) { text.sub(COMPONENT_INDEX) { "#{Regexp.last_match(1)}#{members[Regexp.last_match(2).to_i].last}" } }
        check(catalog, part, index).map do |detail|
          ErrorDetail.new(position.call(detail.path), detail.code, position.call(detail.message.to_s))
        end
      end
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

      ErrorDetail.new(path, "invalid_value", "Unknown catalog #{catalog_id.inspect}. Available catalogs: #{@catalogs.keys.join(', ')}.")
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
