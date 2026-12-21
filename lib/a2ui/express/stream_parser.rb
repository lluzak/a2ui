# frozen_string_literal: true

require "set"

module A2ui
  module Express
    # Reads a streamed Express response chunk by chunk, emitting surfaces as
    # their statements complete. conformance/agent/express/response_streaming.yaml
    # states the rules.
    #
    # Each chunk recompiles the block's complete statements and sends what
    # changed since the last one: a createSurface once a new surface has its
    # root, then updateComponents and updateDataModel deltas. A component
    # naming a variable not assigned yet waits for it. A string still being
    # written in a progressive slot (`text` by default) is closed on a copy
    # and sent, so text types itself in. At `</a2ui>` the block is compiled
    # whole and every surface it touched is validated.
    class StreamParser
      OPEN_TAG = "<a2ui>"
      CLOSE_TAG = "</a2ui>"
      OPEN_TAG_RE = /<a2ui(?:\s[^>]*)?>/i
      CLOSE_TAG_RE = %r{</a2ui\s*>}i
      OPEN_TAG_START_RE = /\G<a2ui\s[^>]*\z/i
      CLOSE_TAG_START_RE = %r{\G</a2ui\s*\z}i
      CLOSE_TAG_AT_RE = %r{\G</a2ui\s*>}i
      LEADING_FENCE_RE = /\A\s*(?:```[a-zA-Z0-9_-]*[ \t]*\r?\n|`+\s*)/
      TRAILING_FENCE_RE = /(?:\r?\n?[ \t]*```[a-zA-Z0-9_-]*|`+)\s*\z/
      OUTER_TRAILING_FENCE_RE = /(?:\s*```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n[ \t]*)?|(?:\A|(?<=\s))`{1,2})\z/
      OUTER_TRAILING_FENCE_PREFIX_RE = /(?:```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n[ \t]*)?|`+)\z/
      OUTER_INLINE_OPEN_BACKTICK_RE = /(?:\A|(?<=\s))`{1,2}\z/
      OUTER_LEADING_FENCE_RE = /\A\s*```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n|\z)/
      OUTER_LEADING_FENCE_PREFIX_RE = /\A\s*(?:`{0,2}|```[a-zA-Z0-9_-]*[ \t]*\r?)\z/
      OUTER_LEADING_FENCE_INLINE_RE = /\A(?:\s*```[a-zA-Z0-9_-]*[ \t]*(?:\r?\n|\z)|`+)/
      OUTER_LEADING_FENCE_INLINE_PREFIX_RE = /\A(?:`+|\s*`{0,2}|\s*```[a-zA-Z0-9_-]*[ \t]*\r?)\z/
      TRAILING_FENCE_CLOSE_RE = /\s*```[a-zA-Z0-9_-]*[ \t]*\r?\n?\z/
      IDENT_RE = /\G[a-zA-Z_][a-zA-Z0-9_]*/
      DATA_ASSIGN_RE = %r{\A\s*\$(?<path>[a-zA-Z0-9_/]*)\s*=(?!=)}
      DEFAULT_PROGRESSIVE_KEYS = %w[text].freeze

      attr_reader :catalog, :messages

      # @param progressive_keys [Array<String>] properties whose unfinished
      #   strings are sent as they grow
      # @param after_rejected_block [Symbol] :end raises at a block that fails;
      #   :continue returns it as a part carrying the error and reads on
      def initialize(catalogs, validate: true, progressive_keys: DEFAULT_PROGRESSIVE_KEYS, after_rejected_block: :end)
        catalogs = [ catalogs ] unless catalogs.is_a?(Array)
        @catalog = catalogs.first
        @validator = catalogs.one? ? @catalog.validator : MultiCatalogValidator.new(catalogs)
        @sole_catalog_id = @catalog.catalog_id if catalogs.one?
        @validate = validate
        @progressive_keys = progressive_keys.to_set
        @continues = after_rejected_block == :continue
        @compiler = Compiler.new(catalogs)
        @schemas = Schema.all(catalogs).values
        reset
      end

      # @param chunk [String]
      # @return [Array<ResponsePart>] text and messages that became ready
      # @raise [Error] with #partial_results, at a block that fails
      def process_chunk(chunk)
        raise StateError, "The response stream is closed." if @closed

        parts = []
        guard(parts) { feed(chunk.to_s, parts) }
        parts
      end

      # Ends the stream.
      #
      # @return [Array<ResponsePart>] trailing text
      # @raise [ParseError] when it ends inside a block
      def finish
        return [] if @closed

        @closed = true
        parts = []
        guard(parts) do
          if @in_block
            read_block(parts) { raise ParseError, "The response ended inside an #{OPEN_TAG} block, before its #{CLOSE_TAG} tag." } unless @rejected
          elsif !@held.empty?
            rest = @held
            @held = +""
            rest = rest.sub(@inline_backticks ? OUTER_LEADING_FENCE_INLINE_RE : OUTER_LEADING_FENCE_RE, "") if @after_block
            emit_text(parts, rest.sub(TRAILING_FENCE_CLOSE_RE, ""))
          end
        end
        parts
      end

      # @return [Boolean] whether the stream is inside a block
      def in_block?
        !@closed && @in_block
      end

      # @return [Boolean] whether the stream ended inside a block
      def truncated?
        @in_block
      end

      def reset
        @messages = []
        @surfaces = {}
        @closed = false
        @held = +""
        @in_block = false
        @after_block = false
        @inline_backticks = false
        reset_text
        reset_block
      end

      private

      def guard(parts)
        yield
      rescue Error => e
        @closed = true
        e.partial_results = parts.reject(&:error)
        raise
      end

      # Reading past a rejected block, its error becomes a part and the rest
      # of the block is skipped.
      def read_block(parts)
        yield
      rescue Error => e
        raise unless @continues

        parts << ResponsePart.new(error: e)
        @rejected = true
        keep_sent
      end

      def feed(chunk, parts)
        input = @held + chunk
        @held = +""
        until input.empty?
          if @in_block
            input = consume_block(parts, input)
          elsif @after_block
            if input.match?(@inline_backticks ? OUTER_LEADING_FENCE_INLINE_PREFIX_RE : OUTER_LEADING_FENCE_PREFIX_RE)
              @held = input
              return
            end
            input = input.sub(@inline_backticks ? OUTER_LEADING_FENCE_INLINE_RE : OUTER_LEADING_FENCE_RE, "")
            @after_block = false
            @inline_backticks = false
          else
            input = consume_text(parts, input)
          end
        end
      end

      # Text is released once it cannot be the start of a tag or a fence.
      def consume_text(parts, input)
        if (match = OPEN_TAG_RE.match(input))
          before = input[0...match.begin(0)]
          @inline_backticks = before.match?(OUTER_INLINE_OPEN_BACKTICK_RE)
          emit_text(parts, before.sub(OUTER_TRAILING_FENCE_RE, ""))
          reset_text
          @in_block = true
          reset_block
          return input[match.end(0)..]
        end

        tag_start = possible_open_tag(input)
        hold = input[0...tag_start].match(OUTER_TRAILING_FENCE_PREFIX_RE)&.begin(0) || tag_start
        emit_text(parts, input[0...hold])
        @held = input[hold..]
        ""
      end

      def possible_open_tag(text)
        index = text.index("<")
        while index
          return index if tag_prefix?(text, index, OPEN_TAG) || OPEN_TAG_START_RE.match?(text, index)

          index = text.index("<", index + 1)
        end
        text.length
      end

      def tag_prefix?(text, index, tag)
        text.length - index < tag.length && tag.start_with?(text[index..].downcase)
      end

      # A text run drops the whitespace it starts with and holds the
      # whitespace it ends with until more text follows.
      def emit_text(parts, text)
        return if text.empty?

        unless @text_started
          text = text.lstrip
          return if text.empty?

          @text_started = true
        end
        combined = @trailing_space + text
        content = combined.rstrip
        @trailing_space = combined[content.length..]
        parts << ResponsePart.new(text: content) unless content.empty?
      end

      def reset_text
        @text_started = false
        @trailing_space = +""
      end

      def reset_block
        @block = +""
        @scan_pos = 0
        @rejected = false
        @last_prefix = ""
        @emitted = {}
        @existing = @surfaces.keys.to_set
      end

      def consume_block(parts, input)
        @block << input
        close_start, readable_end, @scan_pos = scan_block(@block, @scan_pos)
        unless close_start
          read_block(parts) { emit_ready(parts, readable_end) } unless @rejected
          return ""
        end

        remaining = @block[CLOSE_TAG_AT_RE.match(@block, close_start).end(0)..]
        read_block(parts) { finish_block(parts, close_start) } unless @rejected
        @in_block = false
        @after_block = true
        reset_block
        remaining
      end

      # --- Compiling what has arrived ---

      def emit_ready(parts, ending)
        payload = clean_payload(@block, ending)
        return if payload.nil? || payload.strip.empty?

        prefix, fragment = split_statements(payload)
        ready = []
        if !prefix.strip.empty? && prefix != @last_prefix
          ready.concat(delta(@compiler.units(prefix, partial: true), final: false))
          @last_prefix = prefix
        end
        if (healed = heal(fragment))
          source = prefix.strip.empty? ? healed : "#{prefix}\n#{healed}"
          begin
            units = @compiler.units(source, partial: true)
            snapshot = Marshal.load(Marshal.dump(@emitted))
            ready.concat(delta(units, final: false))
          rescue Error
            @emitted = snapshot if snapshot
          end
        end
        send_messages(parts, ready)
      end

      def finish_block(parts, ending)
        payload = clean_payload(@block, ending) || ""
        units = @compiler.units(payload)
        raise ParseError, "Root target 'root' is not defined." if units.empty?

        units.each { |unit| @compiler.messages_for(unit) }
        ready = delta(units, final: true)
        commit(units)
        send_messages(parts, ready)
      end

      def send_messages(parts, ready)
        ready = merge(ready)
        return if ready.empty?

        @messages.concat(ready)
        parts << ResponsePart.new(messages: ready)
      end

      # The messages that bring what has been sent up to the compiled units,
      # in block order. A scope on a surface that does not exist yet waits
      # for its root, and everything after it waits with it.
      def delta(units, final:)
        known = @existing.dup
        out = []
        units.each_with_index do |unit, index|
          case unit
          when nil then break
          when Compiler::DeleteSurface
            out.concat(once(index) { [ message("deleteSurface", { "surfaceId" => unit.surface_id }) ] })
            known.delete(unit.surface_id)
          when Compiler::CompiledCall
            out.concat(once(index) { [ unit.message ] })
          else
            sent = (@emitted[index] ||= { surface_id: unit.surface_id, created: false, components: {}, data: {} })
            if unit.creates? && !sent[:created]
              raise ValidationError, "Surface '#{unit.surface_id}' already exists; pass update=true to change it." if known.include?(unit.surface_id)

              out.concat(@compiler.messages_for(unit))
              sent[:created] = true
              remember(sent, unit)
            elsif sent[:created] || known.include?(unit.surface_id)
              out.concat(changes(unit, sent))
            elsif final
              raise ValidationError, "Surface '#{unit.surface_id}' does not exist; define root to create it."
            else
              break
            end
            known << unit.surface_id
          end
        end
        out
      end

      def once(index)
        return [] if @emitted[index]

        @emitted[index] = true
        yield
      end

      def changes(unit, sent)
        components = unit.components.reject { |component| sent[:components][component["id"]] == component }
        data = unit.data.reject { |pointer, value| sent[:data].key?(pointer) && sent[:data][pointer] == value }
        remember(sent, unit)

        out = []
        out << message("updateComponents", { "surfaceId" => unit.surface_id, "components" => components }) if components.any?
        data.each do |pointer, value|
          out << message("updateDataModel", { "surfaceId" => unit.surface_id, "path" => pointer, "value" => value })
        end
        out
      end

      def remember(sent, unit)
        unit.components.each { |component| sent[:components][component["id"]] = component }
        unit.data.each { |pointer, value| sent[:data][pointer] = value }
      end

      def message(type, body)
        @compiler.message(type, body)
      end

      # Consecutive component updates for one surface go out as one message.
      def merge(messages)
        messages.each_with_object([]) do |message, merged|
          previous = merged.last
          update = message["updateComponents"]
          target = previous && (previous["updateComponents"] || previous["createSurface"])
          if update && target && target["surfaceId"] == update["surfaceId"] && target["components"]
            target["components"] = (target["components"] + update["components"]).to_h { |c| [ c["id"], c ] }.values
          else
            merged << message
          end
        end
      end

      # What a rejected block sent stays sent.
      def keep_sent
        @emitted.each_value do |sent|
          next unless sent.is_a?(Hash)

          components = sent[:created] ? {} : (@surfaces[sent[:surface_id]] || {})
          @surfaces[sent[:surface_id]] = components.merge(sent[:components]) if sent[:created] || @surfaces.key?(sent[:surface_id])
        end
      end

      # The surfaces as the block left them, checked whole: every reference
      # resolves and every component matches the catalog.
      def commit(units)
        touched = Set.new
        units.each do |unit|
          case unit
          when Compiler::DeleteSurface
            @surfaces.delete(unit.surface_id)
            touched.delete(unit.surface_id)
          when Compiler::CompiledScope
            components = unit.creates? ? {} : (@surfaces[unit.surface_id] || {})
            unit.components.each { |component| components[component["id"]] = component }
            @surfaces[unit.surface_id] = components
            touched << unit.surface_id
          end
        end
        return unless @validate

        touched.each do |surface_id|
          create = { "surfaceId" => surface_id, "catalogId" => @sole_catalog_id }.compact
          @validator.validate!(@compiler.surface_messages(create, @surfaces[surface_id].values, {}))
        end
        units.grep(Compiler::CompiledCall).each { |call| @validator.validate!([ call.message ]) }
      end

      # --- Scanning ---

      # @return [Array(Integer, Integer, Integer)] where `</a2ui>` starts (or
      #   nil), how far the block can be read, and where to resume scanning
      def scan_block(content, start)
        i = start
        n = content.length
        while i < n
          next_i, completed = skip_literal_or_comment(content, i, n)
          if next_i > i
            return [ nil, n, i ] unless completed

            i = next_i
            next
          end
          if content[i] == "<" && (hit = close_tag_at(content, i))
            return [ hit[0], hit[1], i ]
          end

          i += 1
        end
        trailing_raw = n.positive? && "rR".include?(content[n - 1]) && (n < 2 || !identifier_char?(content[n - 2]))
        [ nil, n, trailing_raw || (n.positive? && "/-".include?(content[n - 1])) ? n - 1 : n ]
      end

      def skip_literal_or_comment(content, i, n)
        if raw_string_start?(content, i, n)
          ending = skip_string(content, i + 1, n, raw: true)
          return ending ? [ ending, true ] : [ n, false ]
        end
        if content[i] == '"'
          ending = skip_string(content, i, n, raw: false)
          return ending ? [ ending, true ] : [ n, false ]
        end
        if content[i, 2] == "/*"
          close = content.index("*/", i + 2)
          return close ? [ close + 2, true ] : [ n, false ]
        end
        if content[i] == "#" || %w[// --].include?(content[i, 2])
          j = i + (content[i] == "#" ? 1 : 2)
          while j < n && !"\n\r".include?(content[j])
            return [ j, true ] if content[j] == "<" && close_tag_at(content, j)

            j += 1
          end
          return j < n ? [ j + 1, true ] : [ n, false ]
        end
        [ i, true ]
      end

      def close_tag_at(content, i)
        return [ i, i ] if CLOSE_TAG_AT_RE.match?(content, i)
        return [ nil, i ] if tag_prefix?(content, i, CLOSE_TAG) || CLOSE_TAG_START_RE.match?(content, i)

        nil
      end

      def skip_string(content, start, n, raw:)
        triple = content[start, 3] == '"""'
        delimiter = triple ? '"""' : '"'
        i = start + delimiter.length
        while i < n
          if !raw && content[i] == "\\"
            return nil if i + 1 >= n

            i += 2
            next
          end
          if content[i, delimiter.length] == delimiter
            ending = i + delimiter.length
            # `""` at the very end may still become `"""`.
            return nil if !triple && ending == n && ending - start == 2

            return ending
          end
          i += 1
        end
        nil
      end

      def raw_string_start?(source, i, n)
        "rR".include?(source[i]) && i + 1 < n && source[i + 1] == '"' && (i.zero? || !identifier_char?(source[i - 1]))
      end

      def identifier_char?(char)
        char.match?(/[\p{XID_Continue}]/)
      end

      def clean_payload(block, ending)
        text = block[0...ending]
        stripped = text.lstrip
        return if !stripped.empty? && stripped.length <= 3 && "```".start_with?(stripped)
        return if stripped.start_with?("```") && !stripped.include?("\n")

        text.sub(LEADING_FENCE_RE, "").sub(TRAILING_FENCE_RE, "")
      end

      # Splits source into its complete statements and the one still arriving.
      def split_statements(source)
        cursor = { depth: 0, token: false, equals: false, rhs: false, closed: false, complete: 0 }
        i = 0
        n = source.length
        while i < n
          next_i, closed_string = step_string_or_comment(source, i, n)
          if next_i > i
            if closed_string && cursor[:depth].zero? && cursor[:equals]
              cursor.merge!(rhs: true, closed: true, complete: next_i)
            end
            i = next_i
            next
          end
          step_code(source, i, n, cursor)
          i += 1
        end
        [ source[0...cursor[:complete]], source[cursor[:complete]..] ]
      end

      def step_string_or_comment(source, i, n)
        if raw_string_start?(source, i, n)
          ending = skip_string(source, i + 1, n, raw: true)
          return ending.nil? || (ending == n && ending - (i + 1) == 2) ? [ n, false ] : [ ending, true ]
        end
        if source[i] == '"'
          ending = skip_string(source, i, n, raw: false)
          return ending.nil? || (ending == n && ending - i == 2) ? [ n, false ] : [ ending, true ]
        end
        if source[i, 2] == "/*"
          close = source.index("*/", i + 2)
          return close ? [ close + 2, false ] : [ n, false ]
        end
        if source[i] == "#" || %w[// --].include?(source[i, 2])
          newline = source.index("\n", i)
          return [ newline || n, false ]
        end
        [ i, false ]
      end

      def step_code(source, i, n, cursor)
        char = source[i]
        if "([{".include?(char)
          cursor[:depth] += 1
          cursor[:token] = true
          cursor.merge!(rhs: true, closed: false) if cursor[:equals]
        elsif ")]}".include?(char)
          return unless cursor[:depth].positive?

          cursor[:depth] -= 1
          cursor.merge!(rhs: true, closed: true, complete: i + 1) if cursor[:depth].zero? && (cursor[:equals] || cursor[:token])
        elsif cursor[:depth].zero? && "\n;".include?(char)
          if cursor[:closed] || (cursor[:equals] && cursor[:rhs])
            cursor.merge!(token: false, equals: false, rhs: false, closed: false, complete: i + 1)
          elsif !cursor[:token]
            cursor[:complete] = i + 1
          end
        elsif !char.match?(/\s/)
          if cursor[:depth].zero? && char == "=" && (i + 1 >= n || source[i + 1] != "=")
            cursor.merge!(equals: true, token: true)
            return
          end
          cursor[:token] = true
          cursor[:rhs] = true if cursor[:depth].zero? && cursor[:equals]
        end
      end

      # --- Progressive strings ---

      # Closes a string left open at the end of the fragment, when it fills
      # a progressive slot, so the statement compiles as it stands.
      def heal(fragment)
        return if @progressive_keys.empty? || fragment.strip.empty?

        state = unclosed_string(fragment)
        return unless state

        start, delimiter, raw, brackets, calls = state
        return if fragment[start..].lstrip.downcase.start_with?("http://", "https://", "data:")
        return unless progressive_slot?(fragment, calls)

        healed = fragment
        healed = healed[0...-1] if !raw && healed[/\\+\z/].to_s.length.odd?
        if delimiter == '"""' && healed[start..].end_with?('"')
          return if raw

          healed = "#{healed[0...-1]}\\\""
        end
        "#{healed}#{delimiter}#{brackets.reverse.map { |b| { '(' => ')', '[' => ']', '{' => '}' }[b] }.join}"
      end

      def unclosed_string(fragment)
        i = 0
        n = fragment.length
        brackets = []
        calls = []
        last = nil
        while i < n
          raw = raw_string_start?(fragment, i, n)
          if raw || fragment[i] == '"'
            quote = raw ? i + 1 : i
            delimiter = fragment[quote, 3] == '"""' ? '"""' : '"'
            ending = skip_closed_string(fragment, quote, n, raw)
            return [ quote + delimiter.length, delimiter, raw, brackets, calls ] unless ending

            i = ending
            next
          end
          if fragment[i, 2] == "/*"
            close = fragment.index("*/", i + 2)
            return unless close

            i = close + 2
            next
          end
          if fragment[i] == "#" || %w[// --].include?(fragment[i, 2])
            newline = fragment.index("\n", i)
            return unless newline

            i = newline + 1
            next
          end
          if (match = IDENT_RE.match(fragment, i))
            last = match[0]
            calls.last[:ident] = last if calls.any? && brackets.last == "("
            i = match.end(0)
            next
          end
          last = punctuation(fragment[i], brackets, calls, last)
          i += 1
        end
        nil
      end

      def skip_closed_string(source, quote, n, raw)
        triple = source[quote, 3] == '"""'
        delimiter = triple ? '"""' : '"'
        i = quote + delimiter.length
        while i < n
          if !raw && source[i] == "\\"
            return nil if i + 1 >= n

            i += 2
            next
          end
          return i + delimiter.length if source[i, delimiter.length] == delimiter

          i += 1
        end
        nil
      end

      def punctuation(char, brackets, calls, last)
        in_call = calls.any? && brackets.last == "("
        case char
        when "("
          brackets << "("
          calls << { name: last.to_s, index: 0, keyword: nil, ident: nil }
          nil
        when "[", "{"
          brackets << char
          nil
        when ")", "]", "}"
          calls.pop if brackets.pop == "(" && calls.any?
          nil
        when ","
          calls.last.merge!(index: calls.last[:index] + 1, keyword: nil, ident: nil) if in_call
          last
        when "="
          calls.last[:keyword] = calls.last[:ident] if in_call && calls.last[:ident]
          last
        else
          char.match?(/\s/) ? last : nil
        end
      end

      def progressive_slot?(fragment, calls)
        if calls.empty?
          match = DATA_ASSIGN_RE.match(fragment)
          return false unless match

          return @progressive_keys.include?(match[:path].sub(%r{/+\z}, "").split("/").last.to_s)
        end

        frame = calls.last
        # ponytail: a name several catalogs define reads as the first one's.
        schema = @schemas.find { |candidate| candidate.components.key?(frame[:name]) }
        return false unless schema
        return @progressive_keys.include?(frame[:keyword]) if frame[:keyword]

        properties = schema.component(frame[:name]).properties - %w[checks @checks]
        frame[:index] < properties.size && @progressive_keys.include?(properties[frame[:index]])
      end
    end
  end
end
