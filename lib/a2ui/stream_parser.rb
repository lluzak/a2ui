# frozen_string_literal: true

require "json"
require "set"

module A2ui
  # Parses A2UI out of a model's token stream, emitting UI as it arrives.
  #
  # Waiting for a response to finish before showing anything wastes the
  # seconds a model spends writing. Because the protocol asks for components
  # top-down - root first, parents before children - a surface can be created
  # and filled in as the tokens land.
  #
  # Three things are emitted as soon as they are recognisable: conversational
  # text, a `createSurface` message, and each component that closes. A
  # component still being written is emitted too, healed and re-emitted when
  # more of it arrives, so text appears to type itself into place.
  #
  # Nothing is emitted twice: a component is only re-sent when its content
  # actually changed.
  class StreamParser
    attr_reader :catalog

    # @param catalogs [Catalog, Array<Catalog>] several when a reply may draw
    #   on more than one
    def initialize(catalogs, validate: true)
      catalogs = [ catalogs ] unless catalogs.is_a?(Array)
      @catalog = catalogs.first
      @validator = catalogs.one? ? @catalog.validator : MultiCatalogValidator.new(catalogs)
      @validate = validate
      @protocol_version = Specification.for(catalog.version).protocol_version
      reset
    end

    # Feeds the next chunk of the stream.
    #
    # Text is passed through verbatim, whitespace included: a host
    # concatenating the text parts must get back exactly what the model
    # wrote outside its A2UI blocks.
    #
    # @param chunk [String]
    # @return [Array<ResponsePart>] whatever became renderable, possibly empty
    def process_chunk(chunk)
      @buffer += chunk.to_s
      parts = []

      parts.concat(consume_buffer)
      parts.concat(flush_partial_component)

      parts.reject { |part| part.text.empty? && part.messages.nil? }
    end

    # Ends the stream, returning any trailing conversational text.
    #
    # @return [Array<ResponsePart>]
    def finish
      parts = []

      unless @in_block
        parts << ResponsePart.new(text: @buffer) unless @buffer.empty?
      end

      @buffer = +""
      parts
    end

    # Whether the stream ended inside a block that was never closed, which
    # means the model was cut off partway through a payload.
    #
    # @return [Boolean]
    def truncated?
      @in_block
    end

    # Every A2UI message seen so far, in order, across all blocks.
    #
    # @return [Array<Hash>]
    def messages
      @messages
    end

    # Forgets everything, including which components have been sent.
    #
    # @return [void]
    def reset
      @buffer = +""
      @messages = []
      @in_block = false
      @surface_id = nil
      @emitted_components = {}
      @emitted_surfaces = Set.new
      @pending_components = []
      @partial_component_signature = nil
      reset_json_state
    end

    private

    def reset_json_state
      @json = +""
      @stack = []
      @in_string = false
      @escaped = false
    end

    # Walks the buffer, switching between conversational text and A2UI JSON
    # at the tags. Text is released only once it cannot be the start of a tag,
    # so a tag split across two chunks is never shown to the user.
    def consume_buffer
      parts = []

      loop do
        if @in_block
          close_index = @buffer.index(Constants::CLOSE_TAG)

          if close_index
            parts.concat(consume_json(@buffer[0...close_index]))
            @buffer = @buffer[(close_index + Constants::CLOSE_TAG.length)..]
            @in_block = false
            reset_json_state
            next
          end

          held = held_back_length(@buffer, Constants::CLOSE_TAG)
          break if held == @buffer.length

          parts.concat(consume_json(@buffer[0...(@buffer.length - held)]))
          @buffer = @buffer[(@buffer.length - held)..]
          break
        end

        open_index = @buffer.index(Constants::OPEN_TAG)

        if open_index
          text = @buffer[0...open_index]
          parts << ResponsePart.new(text: text) unless text.empty?
          @buffer = @buffer[(open_index + Constants::OPEN_TAG.length)..]
          @in_block = true
          next
        end

        held = held_back_length(@buffer, Constants::OPEN_TAG)
        if @buffer.length > held
          text = @buffer[0...(@buffer.length - held)]
          parts << ResponsePart.new(text: text) unless text.empty?
          @buffer = @buffer[(@buffer.length - held)..]
        end
        break
      end

      parts
    end

    # How much of the tail could still turn into `tag` once more arrives.
    def held_back_length(buffer, tag)
      (1...tag.length).reverse_each do |length|
        return length if buffer.end_with?(tag[0, length])
      end

      0
    end

    # Scans JSON one character at a time, recognising objects as they close.
    def consume_json(fragment)
      parts = []

      fragment.each_char do |character|
        if @in_string
          append_string_character(character)
          next
        end

        # Between top-level values there is nothing worth keeping - only an
        # opening bracket starts a value we care about.
        if @stack.empty?
          push(character) if character == "{" || character == "["
          next
        end

        case character
        when '"'
          @in_string = true
          @escaped = false
          @json << character
        when "{", "["
          push(character)
        when "}"
          @json << character
          parts.concat(close_object)
        when "]"
          @stack.pop
          @json << character
        else
          @json << character
        end
      end

      parts
    end

    def push(character)
      @stack << [ character, @json.length ]
      @json << character
    end

    def append_string_character(character)
      @json << character

      if @escaped
        @escaped = false
      elsif character == "\\"
        @escaped = true
      elsif character == '"'
        @in_string = false
      end
    end

    def close_object
      frame = @stack.pop
      return [] if frame.nil?

      candidate = @json[frame.last..]
      object = parse_object(candidate)
      return [] if object.nil?

      @partial_component_signature = nil
      parts = handle_object(object)
      discard(frame.last, candidate.length) if @stack.empty? || @stack.length == 1

      parts
    end

    def parse_object(candidate)
      return nil unless candidate.start_with?("{") && candidate.end_with?("}")

      parsed = JSON.parse(candidate)
      parsed.is_a?(Hash) ? parsed : nil
    rescue JSON::ParserError
      nil
    end

    # Objects are dropped from the buffer once handled, so a long response
    # does not turn every closing brace into a rescan of everything before it.
    def discard(start_index, length)
      @json = @json[0...start_index] + @json[(start_index + length)..].to_s
      @stack = @stack.map { |character, index| [ character, index > start_index ? index - length : index ] }
    end

    def handle_object(object)
      return handle_component(object) if component?(object)
      return handle_message(object) if message?(object)

      []
    end

    def component?(object)
      object.key?("id") && object.key?("component")
    end

    def message?(object)
      Constants::MESSAGE_KEYS.any? { |key| object.key?(key) }
    end

    def handle_component(component)
      track_surface_id
      return [] if @surface_id.nil?

      # A component belonging to a createSurface that has not closed yet
      # cannot go out first: the renderer has no surface to put it on.
      return hold(component) if awaiting_surface?
      return [] unless changed?(component)

      emit(component_message([ component ]))
    end

    def awaiting_surface?
      !@emitted_surfaces.include?(@surface_id) && @json.include?(%("#{Constants::CREATE_SURFACE_KEY}"))
    end

    def hold(component)
      @pending_components.reject! { |held| held["id"] == component["id"] }
      @pending_components << component
      []
    end

    def handle_message(message)
      key = (message.keys - [ "version" ]).first
      body = message[key]
      @surface_id = body["surfaceId"] if body.is_a?(Hash) && body["surfaceId"]
      @messages << message

      case key
      when Constants::CREATE_SURFACE_KEY then emit_create_surface(message, body)
      when Constants::UPDATE_COMPONENTS_KEY then emit_remaining_components(body)
      else emit(message)
      end
    end

    def emit_create_surface(message, body)
      return [] unless @emitted_surfaces.add?(@surface_id)

      # Components the envelope carried are sent separately, after it, so the
      # surface exists before anything is placed on it - and so components
      # that already streamed out are not rendered a second time.
      envelope = message
      components = @pending_components
      @pending_components = []

      if body.is_a?(Hash) && body.key?("components")
        components += body["components"].is_a?(Array) ? body["components"] : []
        envelope = message.merge(
          Constants::CREATE_SURFACE_KEY => body.reject { |property, _| property == "components" }
        )
      end

      emit(envelope) + emit_components(unemitted(components))
    end

    def emit_remaining_components(body)
      return [] unless body.is_a?(Hash)

      emit_components(unemitted(body["components"]))
    end

    def emit_components(components)
      return [] if components.empty?

      emit(component_message(components))
    end

    def unemitted(components)
      return [] unless components.is_a?(Array)

      deduplicated = components.select { |component| component.is_a?(Hash) }
        .reverse.uniq { |component| component["id"] }.reverse

      deduplicated.select { |component| changed?(component) }
    end

    def component_message(components)
      {
        "version" => @protocol_version,
        Constants::UPDATE_COMPONENTS_KEY => {
          "surfaceId" => @surface_id,
          "components" => components
        }
      }
    end

    # True when this component has not been sent, or has changed since it was.
    def changed?(component)
      id = component["id"]
      return false unless id.is_a?(String)

      signature = JSON.generate(component)
      return false if @emitted_components[[ @surface_id, id ]] == signature

      @emitted_components[[ @surface_id, id ]] = signature
      true
    end

    # A component still being written: heal what has arrived and emit it, so
    # its text appears as the model types it.
    def flush_partial_component
      return [] unless @in_block

      frame = @stack.reverse.find { |character, _| character == "{" }
      return [] if frame.nil?

      healed = JsonHealer.heal(@json[frame.last..], cuttable_keys: catalog.cuttable_keys)
      return [] if healed.nil?

      component = parse_object(healed)
      return [] if component.nil? || !component?(component)

      signature = JSON.generate(component)
      return [] if signature == @partial_component_signature

      @partial_component_signature = signature
      handle_component(component)
    end

    # Partial messages are schema-checked but not held to the structural
    # rules: mid-stream, a parent legitimately points at children that have
    # not arrived and the root may still be on its way.
    def emit(message)
      if @validate
        begin
          @validator.validate!(message, allow_dangling_references: true, allow_missing_root: true)
        rescue ValidationError
          return []
        end
      end

      [ ResponsePart.new(messages: [ message ], final: false) ]
    end

    def track_surface_id
      @surface_id ||= @json[/"surfaceId"\s*:\s*"([^"]+)"/, 1]
    end
  end
end
