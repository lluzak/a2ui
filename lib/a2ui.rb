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
require "a2ui/multi_catalog_validator"
require "a2ui/response_part"
require "a2ui/payload_fixer"
require "a2ui/block_lexer"
require "a2ui/parser"
require "a2ui/json_healer"
require "a2ui/stream_parser"
require "a2ui/prompt_generator"
require "a2ui/express/parser"
require "a2ui/express/source_repair"
require "a2ui/express/schema"
require "a2ui/express/compiler"
require "a2ui/express/decompiler"
require "a2ui/express/prompt"
require "a2ui/express/stream_parser"
require "a2ui/inference_formats"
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
    # @param version [String] protocol version, v1.0 by default
    # @param catalogs [Array<CatalogConfig>, nil] in preference order
    # @param accepts_inline_catalogs [Boolean]
    # @param inference [Symbol] the notation the model writes, :json
    # @return [Format]
    def format(version: Constants::DEFAULT_VERSION, catalogs: nil, accepts_inline_catalogs: false,
      inference: :json)
      Format.new(version: version, catalogs: catalogs, accepts_inline_catalogs: accepts_inline_catalogs,
        inference: inference)
    end

    # v1.0 with the bundled Basic Catalog. Memoised: loading and pruning
    # schemas is not free.
    #
    # @return [Format]
    def default_format
      @default_format ||= format
    end

    # A message's conversational text with any A2UI blocks taken out.
    #
    # @param content [String, Object] a message's content
    # @param format [Format] whose tags mark the blocks
    # @return [String]
    def prose_in(content, format: default_format)
      inference = format.inference
      return content.to_s unless content.is_a?(String) && content.include?(inference.open_tag)

      BlockLexer.for(inference)
        .tokenize(content).map(&:text).join(" ").strip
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
      parser = (format || default_format).parser
      return nil unless parser.a2ui?(text)

      messages = parser
        .parse(text, validate: !format.nil?)
        .filter_map(&:messages)
        .flatten(1)
      messages.empty? ? nil : messages
    rescue Error
      nil
    end

    # Replays every A2UI payload in a conversation, in order, into surface
    # state.
    #
    # Surfaces accumulate over several turns. Rebuilding them from the history
    # rather than holding them in memory means any process can draw the
    # current surface, and a reloaded page shows what a live one does.
    #
    # @param messages [Enumerable<#message_text>] the conversation, oldest first
    # @param format [Format] the catalogs to draw with
    # @param up_to [#message_text, nil] stop after this message, to see the
    #   surfaces as they stood at that point
    # @param functions [Renderer::Functions] what bindings may call
    # @return [Renderer::MessageProcessor] holding every surface. The agent's
    #   callRendererFunction messages are not run again: they were answered
    #   when they arrived.
    def surfaces_in(messages, format: default_format, up_to: nil, functions: Renderer::Functions.new)
      # payload_in has already validated each one against the format.
      processor = Renderer::MessageProcessor.new(catalogs: format.catalogs, functions: functions,
        validate: false, answer_calls: false)

      messages.each do |message|
        payload = payload_in(message, format: format)
        processor.process(payload) if payload
        break if up_to && message.equal?(up_to)
      end

      processor
    end

    # The surfaces one message created or changed, as they stood after it.
    #
    # @param message [#message_text]
    # @param history [Enumerable<#message_text>] the conversation it belongs to
    # @param format [Format]
    # @param functions [Renderer::Functions]
    # @return [Array<Renderer::Surface>]
    def surfaces_for(message, history:, format: default_format, functions: Renderer::Functions.new)
      payload = payload_in(message, format: format)
      return [] if payload.nil?

      processor = surfaces_in(history, format: format, up_to: message, functions: functions)
      payload.filter_map { |entry| surface_id_in(entry) }.uniq.filter_map { |id| processor.surface(id) }
    end

    private

    def surface_id_in(message)
      body = message.values.grep(Hash).first if message.is_a?(Hash)
      body&.dig(Constants::SURFACE_ID_KEY)
    end
  end
end
