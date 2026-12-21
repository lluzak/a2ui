# frozen_string_literal: true

module A2ui
  module Renderer
    # Which URLs an agent may make a surface load or open: the baseline of
    # upstream's URL security policy. A URL is blocked, never cleaned up,
    # since a parser that drops a tab or a backslash reads a different URL
    # from the one that was checked.
    module UrlPolicy
      UNSAFE = /[\s\\\p{Cc}\p{Cf}]/
      SCHEME = /\A[a-z][a-z0-9+.-]*:/i
      # Written with `//`, a host and no userinfo: `https:host` resolves
      # against the page, and `https://good@evil` goes to evil.
      HTTP = %r{\Ahttps?://[^/?#@]+(?:[/?#]|\z)}i
      # Not SVG, which can carry script.
      MEDIA_DATA = %r{\Adata:(?:image|audio|video)/(?!svg\+xml)}i
      CONTACT = /\A(?:mailto|tel):./i

      module_function

      # @return [String, nil] the URL, or nil when a surface must not load it
      def media(url)
        return nil unless clean?(url)
        return url if url.match?(HTTP) || url.match?(MEDIA_DATA)

        url unless url.match?(SCHEME) || url.start_with?("//")
      end

      # @return [String, nil] the URL, or nil when a surface must not open it
      def navigation(url)
        url if clean?(url) && (url.match?(HTTP) || url.match?(CONTACT))
      end

      # @api private
      def clean?(url)
        url.is_a?(String) && !url.empty? && !url.match?(UNSAFE)
      end
    end
  end
end
