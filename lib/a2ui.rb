# frozen_string_literal: true

require "a2ui/version"
require "a2ui/errors"
require "a2ui/constants"
require "a2ui/specification"
require "a2ui/schema_pruner"
require "a2ui/catalog_provider"
require "a2ui/catalog_config"
require "a2ui/catalog"
require "a2ui/property_behavior"
require "a2ui/component_references"
require "a2ui/integrity_checker"
require "a2ui/validator"
require "a2ui/response_part"
require "a2ui/payload_fixer"
require "a2ui/block_lexer"
require "a2ui/parser"
require "a2ui/json_healer"
require "a2ui/stream_parser"
require "a2ui/prompt_generator"
require "a2ui/client_event"
require "a2ui/format"
require "a2ui/renderer/coercion"
require "a2ui/renderer/data_model"
require "a2ui/renderer/expression"
require "a2ui/renderer/functions"
require "a2ui/renderer/data_context"
require "a2ui/renderer/component"
require "a2ui/renderer/property_binder"
require "a2ui/renderer/surface"
require "a2ui/renderer/message_processor"
require "a2ui/renderer/html"
require "a2ui/renderer/html/component"
require "a2ui/renderer/html/components/default"

# A Ruby port of the A2UI agent SDK (https://github.com/google/A2UI): teach a
# model a component catalog, pull its payloads back out of the reply, and check
# them before a renderer sees them. Protocol v0.9.1 and v1.0.
module A2ui
  class << self
    #   format = A2ui.format(version: "1.0")
    #   format.prompt(role: "You plan trips.")
    #
    # @param version [String] protocol version, v0.9.1 by default
    # @param catalogs [Array<CatalogConfig>, nil] in preference order
    # @param accepts_inline_catalogs [Boolean]
    # @return [Format]
    def format(version: Constants::DEFAULT_VERSION, catalogs: nil, accepts_inline_catalogs: false)
      Format.new(version: version, catalogs: catalogs, accepts_inline_catalogs: accepts_inline_catalogs)
    end

    # v0.9.1 with the bundled Basic Catalog. Memoised: loading and pruning
    # schemas is not free.
    #
    # @return [Format]
    def default_format
      @default_format ||= format
    end

    # A message's conversational text with any A2UI blocks taken out.
    #
    # @param content [String, Object] a message's content
    # @return [String]
    def prose_in(content)
      return content.to_s unless content.is_a?(String) && content.include?(Constants::OPEN_TAG)

      BlockLexer.new.tokenize(content).map(&:text).join(" ").strip
    end

    # The A2UI capabilities a client sent in request metadata, for
    # Format#catalog_for.
    #
    # @param metadata [Hash]
    # @return [Hash, nil]
    def capabilities_in(metadata)
      return nil unless metadata.is_a?(Hash)

      metadata[Constants::CLIENT_CAPABILITIES_KEY] || metadata[Constants::CLIENT_CAPABILITIES_KEY.to_sym]
    end

    # The A2UI payload an agent wrote into its reply.
    #
    # Returns nil for a payload that fails to compile or validate, rather than
    # raising: this is for asking whether a message carries a surface. Parse
    # with Format#parser to hear why one was rejected.
    #
    # @param message [#message_text] anything carrying the reply's text
    # @param format [Format, nil] validates against it when given
    # @return [Array<Hash>, nil] the messages, or nil when there are none
    def payload_in(message, format: nil)
      text = message.respond_to?(:message_text) ? message.message_text : nil
      return nil unless text.is_a?(String) && text.include?(Constants::OPEN_TAG)

      messages = (format || default_format).parser
        .parse(text, validate: !format.nil?)
        .filter_map(&:messages)
        .flatten(1)
      messages.empty? ? nil : messages
    rescue Error
      nil
    end
  end
end
