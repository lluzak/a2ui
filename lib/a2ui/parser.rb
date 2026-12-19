# frozen_string_literal: true

require "json"

module A2ui
  # Turns a model's raw response into validated A2UI messages.
  #
  # The model is asked to wrap payloads in its format's tags and to leave
  # conversation outside them, so parsing is: find the blocks, compile each
  # with the format, validate the messages against the catalog.
  class Parser
    attr_reader :catalogs, :inference

    # @param catalogs [Catalog, Array<Catalog>] several when a reply may draw
    #   on more than one, each component naming its own
    # @param inference [#compile] the notation the blocks are written in
    def initialize(catalogs, inference: InferenceFormats::Json.new)
      @catalogs = catalogs.is_a?(Array) ? catalogs : [ catalogs ]
      @inference = inference
      @lexer = BlockLexer.for(inference)
    end

    # @return [Catalog] the first catalog
    def catalog
      catalogs.first
    end

    # @return [Validator, MultiCatalogValidator]
    def validator
      @validator ||= catalogs.one? ? catalog.validator : MultiCatalogValidator.new(catalogs)
    end

    # @param content [String]
    # @param complete [Boolean] require the block to be closed
    # @return [Boolean] whether the content contains an A2UI block
    def a2ui?(content, complete: false)
      return false unless content.to_s.include?(inference.open_tag)

      complete ? content.include?(inference.close_tag) : true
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
          "No A2UI block found: expected #{inference.open_tag} ... #{inference.close_tag} in the response."
      end

      blocks.each do |block|
        raise ParseError, "A2UI block was not closed with #{inference.close_tag}." unless block.final?
        raise ParseError, "A2UI block is empty." if block.raw.empty?
      end

      parts
    end

    # @param raw [String] the contents of one A2UI block
    # @param validate [Boolean]
    # @return [Array<Hash>] the messages the block carries
    def compile(raw, validate: true)
      messages = inference.compile(raw, catalog: target)
      return messages unless validate

      # A block that creates no surface updates one the renderer already
      # holds, so its root and the ids it points at may be there already.
      updating = messages.none? { |message| message.key?("createSurface") }
      validator.validate!(messages, allow_dangling_references: updating, allow_missing_root: updating)
      messages
    end

    # Renders messages back into the wire form a model is asked to produce.
    # Useful for building few-shot examples out of payloads you already have.
    #
    # @param messages [Array<Hash>, Hash]
    # @return [String]
    def decompile(messages)
      payload = messages.is_a?(Array) ? messages : [ messages ]

      "#{inference.open_tag}\n#{inference.decompile(payload, catalog: target)}\n#{inference.close_tag}"
    end

    private

    def target
      catalogs.one? ? catalog : catalogs
    end
  end
end
