# frozen_string_literal: true

module A2ui
  # Splits a model response into conversational text and A2UI blocks.
  #
  # A plain `String#split` on the closing tag is not enough: the tag text can
  # legitimately appear inside a JSON string value, and a model that writes
  # `"text": "use </a2ui-json> to close"` would otherwise have its block cut
  # in half. The scan therefore tracks string literals, and escapes within
  # them, so only a tag at the JSON level ends a block.
  class BlockLexer
    MARKDOWN_FENCE_START = /\A```[a-zA-Z-]*\s*/
    MARKDOWN_FENCE_END = /\s*```[a-zA-Z-]*\z/

    def initialize(open_tag: Constants::OPEN_TAG, close_tag: Constants::CLOSE_TAG)
      tag_name = open_tag.delete("<>")
      @open_pattern = /<#{Regexp.escape(tag_name)}\b[^>]*>/i
      @close_pattern = %r{</#{Regexp.escape(tag_name)}\s*>}i
    end

    # @param content [String] the full response text
    # @return [Array<ResponsePart>] parts in the order they appear; a block
    #   left open at the end of the content comes back with `final?` false
    def tokenize(content)
      parts = []
      text = +""
      raw = +""
      inside_block = false
      in_string = false
      escaped = false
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

        if !in_string && (match = @close_pattern.match(content, cursor)) && match.begin(0) == cursor
          parts << build_part(text, raw, final: true)
          text = +""
          raw = +""
          inside_block = false
          cursor = match.end(0)
          next
        end

        character = content[cursor]
        raw << character
        cursor += 1

        if in_string
          if escaped
            escaped = false
          elsif character == "\\"
            escaped = true
          elsif character == '"'
            in_string = false
          end
        elsif character == '"'
          in_string = true
          escaped = false
        end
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
