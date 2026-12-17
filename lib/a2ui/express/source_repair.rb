# frozen_string_literal: true

module A2ui
  module Express
    # Repairs upstream applies before parsing, for slips models make: `--`
    # comments, and an identifier or path broken across a line. Strings and
    # comments are left alone, and line counts are kept so errors still point
    # at the right line.
    module SourceRepair
      IDENT = "[a-zA-Z_][a-zA-Z0-9_]*"
      IDENT_CHARS = "[a-zA-Z0-9_]"

      TOKEN_OR_DASH_COMMENT = Regexp.new(
        '([rR]"""[\s\S]*?"""|[rR]"[^\r\n"]*"|"""(?:\\\\[\s\S]|[^\\\\])*?"""|"(?:\\\\[\s\S]|[^\\\\])*?"|' \
        '(?:#|//)[^\r\n]*|/\*[\s\S]*?\*/)|--([^\r\n]*)'
      )
      DECLARED = /^[ \t]*(#{IDENT})[ \t]*=(?!=)/
      SPLIT_TARGET = /^([ \t]*#{IDENT})[ \t]*(\r?\n)[ \t]*(#{IDENT_CHARS}+)(?=[ \t]*=(?!=))/
      SPLIT_PATH = %r{(\$[a-zA-Z0-9_/]*/)[ \t]*(\r?\n)[ \t]*([a-zA-Z0-9_/]+)}
      IDENT_ONLY = /\A#{IDENT}\z/
      ASSIGNS = /\A[ \t]*=(?!=)/
      SPLIT_ARGUMENT = /([(\[,:=][ \t]*\r?\n?[ \t]*|[(\[,:=][ \t]*)(#{IDENT})[ \t]*(\r?\n)[ \t]*(#{IDENT_CHARS}+)(?=[ \t]*[,)\]}]|\s*\r?\n)/

      module_function

      # @param source [String]
      # @return [String]
      def call(source)
        segments = split(source.to_s)
        depths = nesting(segments)
        code = segments.each_index.reject { |i| segments[i][0] }

        split_starts = Set.new
        code.each do |i|
          each_match(SPLIT_TARGET, segments[i][1]) { |m| split_starts << [ i, m.begin(3) ] if depths[i][m.begin(1)].zero? }
        end

        direct = Set.new
        code.each do |i|
          each_match(DECLARED, segments[i][1]) do |m|
            direct << m[1] if depths[i][m.begin(1)].zero? && !split_starts.include?([ i, m.begin(1) ])
          end
        end

        declared = direct.dup
        code.each do |i|
          each_match(SPLIT_TARGET, segments[i][1]) do |m|
            next unless depths[i][m.begin(1)].zero?

            first = m[1].strip
            declared << (first + m[3]) unless direct.include?(first) || direct.include?(m[3])
          end
        end

        segments.map { |token, text| token ? text : join(text, direct, declared) }.join
      end

      def join(text, direct, declared)
        original = text
        text = text.gsub(SPLIT_PATH) do
          m = Regexp.last_match
          m[3].match?(IDENT_ONLY) && original[m.end(0)..].match?(ASSIGNS) ? m[0] : "#{m[1]}#{m[3]}#{m[2]}"
        end
        text = text.gsub(SPLIT_TARGET) do
          m = Regexp.last_match
          direct.include?(m[1].strip) || direct.include?(m[3]) ? m[0] : "#{m[1]}#{m[3]}#{m[2]}"
        end
        text.gsub(SPLIT_ARGUMENT) do
          m = Regexp.last_match
          joined = m[2] + m[4]
          declared.include?(joined) && !declared.include?(m[2]) && !declared.include?(m[4]) ? "#{m[1]}#{joined}#{m[3]}" : m[0]
        end
      end

      # @return [Array<Array(Boolean, String)>] text split into strings and
      #   comments (true) and code (false), with `--` comments turned into `//`
      def split(source)
        segments = []
        position = 0
        each_match(TOKEN_OR_DASH_COMMENT, source) do |m|
          segments << [ false, source[position...m.begin(0)] ] if m.begin(0) > position
          segments << [ true, m[1] || "//#{m[2]}" ]
          position = m.end(0)
        end
        segments << [ false, source[position..] ] if position < source.length
        segments
      end

      # The bracket depth at each character of each code segment.
      def nesting(segments)
        depth = 0
        segments.map do |token, text|
          next [] if token

          text.each_char.map do |char|
            current = depth
            depth += 1 if "([{".include?(char)
            depth -= 1 if ")]}".include?(char) && depth.positive?
            current
          end
        end
      end

      def each_match(pattern, text, &)
        text.to_enum(:scan, pattern).map { Regexp.last_match }.each(&)
      end
    end
  end
end
