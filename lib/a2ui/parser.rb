# frozen_string_literal: true

require "json"

module A2ui
  # Turns a model's raw response into validated A2UI messages.
  #
  # The model is asked to wrap payloads in `<a2ui-json>` tags and to leave
  # conversation outside them, so parsing is: find the blocks, parse the JSON
  # inside each, validate it against the catalog.
  class Parser
    attr_reader :catalog

    def initialize(catalog)
      @catalog = catalog
      @lexer = BlockLexer.new
    end

    # @param content [String]
    # @param complete [Boolean] require the block to be closed
    # @return [Boolean] whether the content contains an A2UI block
    def a2ui?(content, complete: false)
      return false unless content.to_s.include?(Constants::OPEN_TAG)

      complete ? content.include?(Constants::CLOSE_TAG) : true
    end

    # Splits a response and compiles every A2UI block in it.
    #
    # @param content [String]
    # @param validate [Boolean] check each block against the catalog
    # @return [Array<ResponsePart>]
    # @raise [CompilationError] wrapping the first block that fails, carrying
    #   the parts that compiled before it so a caller can still use them
    def parse(content, validate: true)
      parts = unwrap(content)
      compiled = []

      parts.each do |part|
        if part.raw
          begin
            part.messages = compile(part.raw, validate: validate)
          rescue Error => e
            raise CompilationError.new(e.message, raw_content: part.raw, partial_results: compiled)
          end
        end

        compiled << part
      end

      parts
    end

    # Splits a response into parts without parsing the blocks.
    #
    # @param content [String]
    # @return [Array<ResponsePart>]
    # @raise [ParseError] when there is no complete A2UI block to find
    def unwrap(content)
      parts = @lexer.tokenize(content.to_s)
      blocks = parts.select(&:a2ui?)

      if blocks.empty?
        raise ParseError,
          "No A2UI block found: expected #{Constants::OPEN_TAG} ... #{Constants::CLOSE_TAG} in the response."
      end

      blocks.each do |block|
        raise ParseError, "A2UI block was not closed with #{Constants::CLOSE_TAG}." unless block.final?
        raise ParseError, "A2UI block is empty." if block.raw.empty?
      end

      parts
    end

    # @param raw [String] the contents of one A2UI block
    # @param validate [Boolean]
    # @return [Array<Hash>] the messages the block carries
    def compile(raw, validate: true)
      messages = PayloadFixer.parse(raw)
      catalog.validator.validate!(messages) if validate
      messages
    end

    # Renders messages back into the wire form a model is asked to produce.
    # Useful for building few-shot examples out of payloads you already have.
    #
    # @param messages [Array<Hash>, Hash]
    # @return [String]
    def decompile(messages)
      payload = messages.is_a?(Array) ? messages : [ messages ]

      "#{Constants::OPEN_TAG}\n#{JSON.pretty_generate(payload)}\n#{Constants::CLOSE_TAG}"
    end
  end
end
