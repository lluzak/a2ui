# frozen_string_literal: true

require "json"

module A2ui
  # The notation a model writes A2UI in. Whatever it is, it compiles to the
  # same wire messages, so validation and rendering never see the difference.
  #
  # A format is stateless and lives as long as the agent; parsers and stream
  # parsers hold the per-response state.
  module InferenceFormats
    # The model writes the wire messages themselves, inside `<a2ui-json>` tags.
    class Json
      def name
        :json
      end

      def open_tag
        Constants::OPEN_TAG
      end

      def close_tag
        Constants::CLOSE_TAG
      end

      # @param catalog [Catalog]
      # @return [String] how the model is told to deliver a payload
      def workflow_rules(_catalog)
        Constants::DEFAULT_WORKFLOW_RULES
      end

      # @param catalog [Catalog, Array<Catalog>]
      # @return [String] the catalogs' own guidance
      def catalog_instructions(catalog)
        each(catalog, &:instructions)
      end

      # @param catalog [Catalog, Array<Catalog>]
      # @return [String] the catalogs as the model is shown them
      def catalog_section(catalog)
        each(catalog, &:render_as_llm_instructions)
      end

      # @param catalog [Catalog, Array<Catalog>]
      # @return [String] few-shot examples, or an empty string
      def examples(catalog, validate: false)
        each(catalog) { |one| one.load_examples(validate: validate) }
      end

      # @param raw [String] the contents of one block
      # @param catalog [Catalog]
      # @return [Array<Hash>] the messages the block carries
      def compile(raw, catalog:)
        PayloadFixer.parse(raw)
      end

      # @param messages [Array<Hash>]
      # @return [String] the contents of a block that compiles to them
      def decompile(messages, catalog: nil)
        JSON.pretty_generate(messages)
      end

      # @return [StreamParser]
      def stream_parser(catalog, validate: true)
        StreamParser.new(catalog, validate: validate)
      end

      private

      def each(catalogs, &block)
        Array(catalogs).map(&block).reject(&:empty?).join("\n\n")
      end
    end

    # The model writes A2UI Express inside `<a2ui>` tags, which compiles to
    # the same messages in roughly a third of the tokens.
    class Express
      def name
        :express
      end

      def open_tag
        "<a2ui>"
      end

      def close_tag
        "</a2ui>"
      end

      # Spans of a block in which a close tag does not end it: the grammar's
      # strings and comments. A close tag on a line comment still counts.
      def opaque
        %r{
          (?<![\p{XID_Continue}])[rR]"""(?:.*?"""|.*\z)
          | """(?:(?:\\.|[^\\])*?"""|.*\z)
          | (?<![\p{XID_Continue}])[rR]"[^\r\n"]*"?
          | "(?:\\.|[^"\\])*(?:"|\z)
          | /\*(?:.*?\*/|.*\z)
          | (?://|--|\#)(?:(?!</a2ui\s*>)[^\r\n])*
        }mx
      end

      # The line an untagged payload starts on: a surface call or an assignment.
      def payload_start
        %r{^[ \t]*(?:surface\s*\(|deleteSurface\s*\(|\$[a-zA-Z0-9_/]*\s*=(?!=)|[a-zA-Z_][a-zA-Z0-9_]*\s*=(?!=))}
      end

      # @return [String] the grammar rules and the protocol's system functions
      def workflow_rules(catalog)
        prompt(catalog).rules
      end

      # @return [String] the catalog's guidance, its JSON examples as Express
      def catalog_instructions(catalog)
        prompt(catalog).instructions
      end

      # @return [String] positional signatures for the catalog's members
      def catalog_section(catalog)
        prompt(catalog).signatures
      end

      # @return [String] the catalogs' examples, written as Express
      def examples(catalog, validate: false)
        prompt(catalog).examples(validate: validate)
      end

      # @param raw [String] the contents of one block
      # @param catalog [Catalog, Array<Catalog>]
      # @return [Array<Hash>]
      def compile(raw, catalog:)
        A2ui::Express::Compiler.new(catalog).compile(raw)
      end

      # @param messages [Array<Hash>]
      # @param catalog [Catalog, Array<Catalog>]
      # @return [String]
      def decompile(messages, catalog:)
        A2ui::Express::Decompiler.new(catalog).decompile(messages)
      end

      # @return [A2ui::Express::StreamParser]
      def stream_parser(catalog, validate: true)
        A2ui::Express::StreamParser.new(catalog, validate: validate)
      end

      private

      def prompt(catalog)
        A2ui::Express::Prompt.new(catalog)
      end
    end

    FORMATS = { json: Json, express: Express }.freeze

    # @param format [Symbol, String, #compile] a format's name, or a format
    # @return [#compile]
    def self.for(format)
      return format if format.respond_to?(:compile)

      klass = FORMATS[format.to_s.to_sym]
      raise ArgumentError, "Unknown inference format #{format.inspect}; expected one of #{FORMATS.keys.join(', ')}." unless klass

      klass.new
    end
  end
end
