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
      unwrap(content).any? { |part| part.a2ui? && (!complete || part.final?) }
    end

    # Splits a response and compiles every A2UI block in it. A reply with no
    # block is the model answering in text, and comes back as that text.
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
            raise ParseError, "A2UI block was not closed with #{inference.close_tag}." unless part.final?
            raise ParseError, "A2UI block is empty." if part.raw.empty?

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
    # @return [Array<ResponsePart>] a block the response ended inside comes
    #   back with `final?` false
    def unwrap(content)
      @lexer.tokenize(content.to_s)
    end

    # The inverse of #unwrap: text and raw blocks as one response.
    #
    # @param parts [Array<ResponsePart>]
    # @return [String]
    def wrap(parts)
      parts.flat_map { |part|
        [ (part.text if part.text?), (tagged(part.raw) if part.raw) ]
      }.compact.join("\n")
    end

    # @param raw [String] one A2UI block, with or without its tags
    # @param validate [Boolean]
    # @return [Array<Hash>] the messages the block carries
    def compile(raw, validate: true)
      # A caller may hand over the block with its tags still on.
      raw = unwrap(raw).find(&:a2ui?).raw if raw.lstrip.start_with?(inference.open_tag)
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

      tagged(inference.decompile(payload, catalog: target))
    end

    private

    def tagged(raw)
      "#{inference.open_tag}\n#{raw}\n#{inference.close_tag}"
    end

    def target
      catalogs.one? ? catalog : catalogs
    end
  end
end
