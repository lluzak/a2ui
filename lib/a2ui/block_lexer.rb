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
    MARKDOWN_FENCE_START = /\A```[a-zA-Z0-9_-]*\s*/
    MARKDOWN_FENCE_END = /\s*```[a-zA-Z0-9_-]*\z/
    FENCE_LINE = /^[ \t]*```[a-zA-Z0-9_-]*[ \t]*\r?\n?/
    CLOSING_FENCE = /\r?\n?[ \t]*```[ \t]*\r?\n?\z/
    JSON_STRING = /"(?:\\.|[^"\\])*(?:"|\z)/m
    JSON_PAYLOAD_START = /^[ \t]*(?:\[\s*(?:\{|\]|$)|\{\s*(?:"|\}|$))/

    # @param inference [#open_tag, #close_tag] a format, optionally with
    #   #opaque and #payload_start
    def self.for(inference)
      new(
        open_tag: inference.open_tag,
        close_tag: inference.close_tag,
        opaque: inference.respond_to?(:opaque) ? inference.opaque : JSON_STRING,
        payload_start: inference.respond_to?(:payload_start) ? inference.payload_start : JSON_PAYLOAD_START
      )
    end

    # @param opaque [Regexp] spans of a block in which a close tag does not end it
    # @param payload_start [Regexp] the line an untagged payload starts on
    def initialize(open_tag: Constants::OPEN_TAG, close_tag: Constants::CLOSE_TAG, opaque: JSON_STRING,
      payload_start: JSON_PAYLOAD_START)
      tag_name = Regexp.escape(open_tag.delete("<>"))
      @open_pattern = /<#{tag_name}(?:\s[^>]*)?>/i
      @close_pattern = %r{</#{tag_name}\s*>}i
      @close_here = %r{\G</#{tag_name}\s*>}i
      @opaque = Regexp.new("\\G(?:#{opaque.source})", opaque.options)
      @payload_start = payload_start
    end

    # @param content [String] the full response text
    # @return [Array<ResponsePart>] parts in the order they appear; a block
    #   left open at the end of the content comes back with `final?` false
    def tokenize(content)
      parts = []
      cursor = 0
      recovered = false

      while cursor < content.length
        open = @open_pattern.match(content, cursor)
        stop = open ? open.begin(0) : content.length

        # At most one: a second close tag with no open tag is more likely prose.
        if !recovered && (found = recover(content[cursor...stop]))
          text, raw, length = found
          parts << ResponsePart.new(text: clean(text), raw: raw)
          cursor += length
          recovered = true
          next
        end
        break unless open

        text = clean(content[cursor...stop])
        close = close_of(content, open.end(0))
        return parts << ResponsePart.new(text: text, raw: clean_raw(content[open.end(0)..]), final: false) unless close

        parts << ResponsePart.new(text: text, raw: clean_raw(content[open.end(0)...close.begin(0)]))
        cursor = close.end(0)
      end

      trailing = clean(content[cursor..].to_s)
      parts << ResponsePart.new(text: trailing) unless trailing.empty?
      parts
    end

    private

    # @return [MatchData, nil] the close tag of a block whose body starts at `start`
    def close_of(content, start)
      cursor = start

      while cursor < content.length
        close = @close_here.match(content, cursor)
        return close if close

        span = @opaque.match(content, cursor)&.[](0)
        cursor += span.nil? || span.empty? ? 1 : span.length
      end

      nil
    end

    # A payload closed by a close tag whose open tag the model left out,
    # which it does when it opens a Markdown fence instead.
    #
    # @return [Array(String, String, Integer), nil] the text before the
    #   payload, the payload, and where its close tag ends
    def recover(segment)
      return nil unless @close_pattern.match?(segment)

      fences = segment.to_enum(:scan, FENCE_LINE).map { Regexp.last_match }
      fenced(segment, fences) || bare(segment, fences)
    end

    def fenced(segment, fences)
      fences.each_slice(2) do |fence, _closing|
        close = close_of(segment, fence.end(0)) or next
        body = segment[fence.end(0)...close.begin(0)].sub(CLOSING_FENCE, "")
        next if body.match?(FENCE_LINE)

        raw = clean_raw(body)
        return [ segment[0...fence.begin(0)], raw, close.end(0) ] unless raw.empty?
      end

      nil
    end

    # Looks past fences that open and close before the close tag: what they
    # hold is quoted prose, not the payload.
    def bare(segment, fences)
      from = 0
      fences.each_slice(2) do |_fence, closing|
        break unless closing && close_of(segment, closing.end(0))

        from = closing.end(0)
      end

      start = @payload_start.match(segment, from)&.begin(0) or return nil
      close = close_of(segment, start) or return nil
      raw = clean_raw(segment[start...close.begin(0)])
      raw.empty? ? nil : [ segment[0...start], raw, close.end(0) ]
    end

    # Models often wrap their payload in a Markdown fence even when told to
    # use tags. The fence is presentation, not content, so it is dropped, as
    # is a run of nothing but backticks: what is left of inline-code tags.
    def clean(value)
      cleaned = value.strip.sub(MARKDOWN_FENCE_START, "").sub(MARKDOWN_FENCE_END, "").strip
      cleaned.delete("`").empty? ? "" : cleaned
    end

    # No format starts or ends a payload with a backtick.
    def clean_raw(value)
      clean(value).gsub(/\A`+|`+\z/, "").strip
    end
  end
end
