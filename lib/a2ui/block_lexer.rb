# frozen_string_literal: true

module A2ui
  # Splits a model response into conversational text and A2UI blocks.
  #
  # A plain `String#split` on the closing tag is not enough: the tag text can
  # legitimately appear inside a string value, and a model that writes
  # `"text": "use </a2ui-json> to close"` would otherwise have its block cut
  # in half. Inside a block the scan therefore steps over the format's opaque
  # spans (strings, comments) whole, so only a tag outside them ends a block.
  # A span left open runs to the end of the content, leaving the block open.
  class BlockLexer
    MARKDOWN_FENCE_START = /\A```[a-zA-Z-]*\s*/
    MARKDOWN_FENCE_END = /\s*```[a-zA-Z-]*\z/
    JSON_STRING = /"(?:\\.|[^"\\])*(?:"|\z)/m

    # @param inference [#open_tag, #close_tag] a format, optionally with #opaque
    def self.for(inference)
      opaque = inference.respond_to?(:opaque) ? inference.opaque : JSON_STRING
      new(open_tag: inference.open_tag, close_tag: inference.close_tag, opaque: opaque)
    end

    def initialize(open_tag: Constants::OPEN_TAG, close_tag: Constants::CLOSE_TAG, opaque: JSON_STRING)
      tag_name = open_tag.delete("<>")
      @open_pattern = /<#{Regexp.escape(tag_name)}\b[^>]*>/i
      @close_pattern = %r{</#{Regexp.escape(tag_name)}\s*>}i
      @opaque = Regexp.new("\\G(?:#{opaque.source})", opaque.options)
    end

    # @param content [String] the full response text
    # @return [Array<ResponsePart>] parts in the order they appear; a block
    #   left open at the end of the content comes back with `final?` false
    def tokenize(content)
      parts = []
      text = +""
      raw = +""
      inside_block = false
      cursor = 0

      while cursor < content.length
        unless inside_block
          if (match = @open_pattern.match(content, cursor)) && match.begin(0) == cursor
            inside_block = true
            cursor = match.end(0)
          else
            text << content[cursor]
            cursor += 1
          end
          next
        end

        if (match = @close_pattern.match(content, cursor)) && match.begin(0) == cursor
          parts << build_part(text, raw, final: true)
          text = +""
          raw = +""
          inside_block = false
          cursor = match.end(0)
          next
        end

        span = @opaque.match(content, cursor)&.[](0)
        span = content[cursor] if span.nil? || span.empty?
        raw << span
        cursor += span.length
      end

      if inside_block
        parts << build_part(text, raw, final: false)
      else
        trailing = clean(text)
        parts << ResponsePart.new(text: trailing) unless trailing.empty?
      end

      parts
    end

    private

    def build_part(text, raw, final:)
      ResponsePart.new(text: clean(text), raw: clean(raw), final: final)
    end

    # Models often wrap their JSON in a Markdown fence even when told to use
    # tags. The fence is presentation, not content, so it is dropped.
    def clean(value)
      value.strip.sub(MARKDOWN_FENCE_START, "").sub(MARKDOWN_FENCE_END, "").strip
    end
  end
end
