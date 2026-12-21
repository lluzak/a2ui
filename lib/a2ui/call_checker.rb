# frozen_string_literal: true

module A2ui
  # Checks a v1.0 payload's function calls as the renderer receiving them
  # would: the catalog's schema cannot say who may call a function, whether
  # a surface exists by then, or what an untyped argument may hold.
  class CallChecker
    DIRECTIVES = %w[@path @call].freeze
    CALL_FIELDS = %w[@call catalogId args].freeze
    INDEX = "@index"

    # @param catalogs [Array<Catalog>]
    def initialize(catalogs)
      @catalogs = catalogs
    end

    # @param messages [Array<Hash>]
    # @raise [ValidationError] at the first call a renderer would refuse
    def check!(messages)
      messages.each_with_index do |message, index|
        next unless message.is_a?(Hash)

        Constants::COMPONENT_CARRYING_KEYS.each { |key| declared!(message.dig(key, "components")) if message[key].is_a?(Hash) }
        body = message[Constants::CALL_RENDERER_FUNCTION_KEY]
        renderer_call!(body, messages, index) if body.is_a?(Hash) && body["callFunction"].is_a?(Hash)
      end
    end

    private

    # A property the catalog leaves untyped is not checked by its schema, so
    # a call there could name anything.
    def declared!(node)
      case node
      when Array then node.each { |item| declared!(item) }
      when Hash
        name = node["@call"]
        if name.is_a?(String) && !name.start_with?("@") && !node["catalogId"].is_a?(String) && declaring(name).empty?
          raise ValidationError, "Unrecognized function #{name.inspect}."
        end

        node.each_value { |value| declared!(value) }
      end
    end

    def renderer_call!(body, messages, index)
      call = body["callFunction"]
      name = call["@call"]
      # Left to the schema, which says what is missing.
      return unless name.is_a?(String) && call["catalogId"].is_a?(String)

      subject = "Function call #{body['functionCallId'].inspect}"
      surface_id = body[Constants::SURFACE_ID_KEY]
      if surface_id && !surface?(surface_id, messages, index)
        raise ValidationError, "#{subject} names surface #{surface_id.inspect}, which does not exist."
      end

      catalog = held(call["catalogId"], subject)
      refusal = refusal(catalog, name)
      raise ValidationError, "#{subject} names #{name.inspect}, which #{refusal}." if refusal

      arguments!(call["args"], surface_id ? surface_catalog(surface_id, messages, index) : catalog, subject)
    end

    # The renderer handles messages in order, so a surface deleted before the
    # call, or created only after it, is not there. One the payload never
    # creates may be an earlier reply's.
    def surface?(surface_id, messages, index)
      state = messages[0...index].filter_map { |message| lifecycle(message, surface_id) }.last
      return state == :created if state

      messages[(index + 1)..].filter_map { |message| lifecycle(message, surface_id) }.first != :created
    end

    def lifecycle(message, surface_id)
      return unless message.is_a?(Hash)
      return :created if message.dig(Constants::CREATE_SURFACE_KEY, Constants::SURFACE_ID_KEY) == surface_id

      :deleted if message.dig(Constants::DELETE_SURFACE_KEY, Constants::SURFACE_ID_KEY) == surface_id
    rescue TypeError
      nil
    end

    # @return [Catalog, nil] nil for a surface this payload did not create
    def surface_catalog(surface_id, messages, index)
      created = messages[0...index].reverse.find { |message| lifecycle(message, surface_id) == :created }
      @catalogs.find { |catalog| catalog.catalog_id == created.dig(Constants::CREATE_SURFACE_KEY, "catalogId") } if created
    end

    def held(catalog_id, subject)
      @catalogs.find { |catalog| catalog.catalog_id == catalog_id } or raise ValidationError,
        "#{subject} names catalog #{catalog_id.inspect}, which is not one of the catalogs: #{@catalogs.map(&:catalog_id).join(', ')}."
    end

    def declaring(name)
      @catalogs.select { |catalog| function(catalog, name) }
    end

    def function(catalog, name)
      definition = (catalog.catalog_schema["functions"] || {})[name]
      definition if definition.is_a?(Hash)
    end

    # @return [String, nil] why the agent may not call the function
    def refusal(catalog, name)
      definition = function(catalog, name)
      return "catalog #{catalog.catalog_id.inspect} does not declare" unless definition

      callers = definition["allowedCallers"] || "rendererOnly"
      return "only the renderer may call (allowedCallers is #{callers})" unless Constants::AGENT_CALLERS.include?(callers)

      "requires a user activation, and a call from the agent has none" if definition["requiresUserActivation"]
    end

    # The renderer resolves the arguments as dynamic values, so every object
    # in them is a binding, a call or data, at any depth.
    def arguments!(value, home, subject)
      case value
      when Array then value.each { |item| arguments!(item, home, subject) }
      when Hash
        unknown = value.keys.find { |key| key.to_s.match?(/\A@(?!@)/) && !DIRECTIVES.include?(key) }
        raise ValidationError, "#{subject} holds the unrecognized directive #{unknown.inspect}; escape a plain key as '@#{unknown}'." if unknown
        return binding!(value, subject) if value.key?("@path")

        nested_call!(value, home, subject) if value["@call"].is_a?(String)
        value.each_value { |item| arguments!(item, home, subject) }
      end
    end

    def binding!(value, subject)
      extra = (value.keys - [ "@path" ]).first
      raise ValidationError, "#{subject} holds a data binding with the unrecognized field #{extra.inspect}." if extra
      raise ValidationError, "#{subject} holds a data binding whose '@path' is not a string." unless value["@path"].is_a?(String)
    end

    def nested_call!(call, home, subject)
      name = call["@call"]
      where = "#{subject} holds a call to #{name.inspect}"
      extra = (call.keys - CALL_FIELDS).first
      raise ValidationError, "#{where} with the unrecognized field #{extra.inspect}." if extra
      raise ValidationError, "#{where} whose 'catalogId' is not a string." if call.key?("catalogId") && !call["catalogId"].is_a?(String)
      raise ValidationError, "#{where} whose 'args' is not an object." if call.key?("args") && !call["args"].is_a?(Hash)
      return system_call!(call, where) if name.start_with?("@")

      candidates = [ call.key?("catalogId") ? held(call["catalogId"], where) : home ].compact
      candidates = declaring(name) if candidates.empty?
      refusals = (candidates.empty? ? @catalogs.first(1) : candidates).map { |catalog| refusal(catalog, name) || mismatch(catalog, call) }
      raise ValidationError, "#{where}, which #{refusals.first}." if refusals.all?
    end

    # An untyped argument is the one place the schema does not follow a call.
    #
    # ponytail: checked as its own catalog defines it, so a call nested deeper
    # still that names another catalog's function is refused; check against
    # the catalogs' functions merged if a host needs that.
    def mismatch(catalog, call)
      error = catalog.validator.call_errors(call).first

      "does not match its arguments: #{error}" if error
    end

    def system_call!(call, where)
      raise ValidationError, "#{where} that names a catalogId, but a system function belongs to no catalog." if call.key?("catalogId")
      raise ValidationError, "#{where}, which is not a system function." unless call["@call"] == INDEX

      raise ValidationError, "#{where}, but the arguments are resolved outside any list template, where it has no value."
    end
  end
end
