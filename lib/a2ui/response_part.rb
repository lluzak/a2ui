# frozen_string_literal: true

module A2ui
  # One slice of a model's response.
  #
  # A response interleaves conversation and UI: some prose, a block of A2UI
  # JSON, more prose. Each part holds whichever of those it carries, so a host
  # can render text and surfaces in the order the model produced them.
  class ResponsePart
    attr_reader :text, :raw, :error
    attr_accessor :messages

    # @param text [String] conversational text preceding this part's block
    # @param raw [String, nil] the unparsed contents of an A2UI block
    # @param messages [Array<Hash>, nil] the parsed A2UI messages
    # @param final [Boolean] false when the block was cut off mid-stream
    # @param error [Error, nil] why a block a stream read past was rejected
    def initialize(text: "", raw: nil, messages: nil, final: true, error: nil)
      @text = text
      @raw = raw
      @messages = messages
      @final = final
      @error = error
    end

    # @return [Boolean] whether the block this part came from was closed
    def final?
      @final
    end

    # @return [Boolean] whether this part carries UI rather than prose
    def a2ui?
      !raw.nil? || !messages.nil?
    end

    # @return [Boolean]
    def text?
      !text.to_s.empty?
    end

    def ==(other)
      other.is_a?(ResponsePart) &&
        other.text == text &&
        other.raw == raw &&
        other.messages == messages &&
        other.final? == final?
    end
    alias_method :eql?, :==

    def hash
      [ text, raw, messages, final? ].hash
    end

    def inspect
      "#<#{self.class.name} text=#{text.inspect} messages=#{messages.inspect} final=#{final?}>"
    end
  end
end
