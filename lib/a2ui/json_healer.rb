# frozen_string_literal: true

module A2ui
  # Closes off a JSON fragment that a stream stopped in the middle of.
  #
  # This is what lets a surface render while the model is still writing it:
  # a component whose `text` is half-written can be closed, parsed and shown,
  # then replaced when the rest arrives.
  #
  # Healing is deliberately conservative. A truncated string is only closed
  # when its key is one the catalog marks cuttable - showing half a caption
  # is fine, half an id or a JSON pointer is not, and half a URL renders as a
  # broken image. Anything else comes back as nil rather than as a plausible
  # lie about what the model said.
  module JsonHealer
    KEY_BEFORE_VALUE = /"([^"]+)"\s*:\s*\z/
    DANGLING_KEY = /,?\s*"[^"]*"\s*:\s*\z/
    URL_LIKE_KEY = /"key"\s*:\s*"([^"]+)"/
    URL_KEY_HINTS = %w[url link src href image].freeze
    URL_VALUE_PREFIXES = [ "http://", "https://", "data:", "/" ].freeze
    DATA_KEY_LOOKBEHIND = 200

    module_function

    # @param fragment [String] a JSON fragment, possibly cut mid-token
    # @param cuttable_keys [Array<String>] keys whose string values may be
    #   closed early
    # @return [String, nil] parseable JSON, or nil when the fragment cannot be
    #   closed without inventing content
    def heal(fragment, cuttable_keys: Constants::DEFAULT_CUTTABLE_KEYS)
      healed = fragment.to_s.rstrip
      return nil if healed.empty?

      scan = scan(healed)

      if scan[:in_string]
        return nil unless cuttable?(healed, scan[:last_quote_index], cuttable_keys)

        healed += '"'
      end

      healed = drop_unfinished_property(healed)
      healed = healed.rstrip.delete_suffix(",").rstrip
      healed += scan[:stack].reverse.map { |opening| opening == "{" ? "}" : "]" }.join

      healed
    end

    # A fragment can stop after a key, before its value exists. Closing the
    # brackets over that leaves `"text":}`, which does not parse, so the
    # property goes rather than the whole fragment.
    #
    # @api private
    def drop_unfinished_property(fragment)
      fragment.sub(DANGLING_KEY, "")
    end

    # Tracks strings and brackets in one pass.
    #
    # @api private
    # @return [Hash] the open bracket stack, whether the fragment ends inside
    #   a string, and where that string started
    def scan(fragment)
      stack = []
      in_string = false
      escaped = false
      last_quote_index = -1

      fragment.each_char.with_index do |character, index|
        if escaped
          escaped = false
          next
        end

        case character
        when "\\"
          escaped = true
        when '"'
          in_string = !in_string
          last_quote_index = index if in_string
        else
          next if in_string

          case character
          when "{", "[" then stack << character
          when "}", "]" then stack.pop
          end
        end
      end

      { stack: stack, in_string: in_string, last_quote_index: last_quote_index }
    end

    # @api private
    def cuttable?(fragment, last_quote_index, cuttable_keys)
      prefix = fragment[0...last_quote_index].to_s.rstrip

      # A string that is a key, not a value, has no key to check against - it
      # is still being written and closing it would invent a property name.
      return false unless prefix.end_with?(":")

      key = prefix[KEY_BEFORE_VALUE, 1]
      return false if key.nil?
      return false unless cuttable_keys.include?(key)

      return true unless key == "valueString"

      !url_like?(fragment[(last_quote_index + 1)..].to_s, prefix)
    end

    # A half-written URL is worse than no URL: the renderer fetches it and
    # shows a broken image, then fetches again when the rest arrives.
    #
    # @api private
    def url_like?(value, prefix)
      return true if URL_VALUE_PREFIXES.any? { |scheme| value.start_with?(scheme) }

      recent = prefix[-DATA_KEY_LOOKBEHIND..] || prefix
      data_key = recent.scan(URL_LIKE_KEY).flatten.last
      return false if data_key.nil?

      URL_KEY_HINTS.any? { |hint| data_key.downcase.include?(hint) }
    end
  end
end
