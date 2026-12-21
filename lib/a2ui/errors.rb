# frozen_string_literal: true

module A2ui
  # Base error for everything raised by the A2UI port.
  class Error < StandardError
    # What a stream returned before it failed, for a caller that keeps it.
    attr_writer :partial_results

    def partial_results
      @partial_results || []
    end
  end

  # Raised when a catalog or protocol version cannot be resolved or configured.
  class CatalogError < Error; end

  # Raised when raw model output cannot be turned into an A2UI payload.
  class ParseError < Error; end

  # Raised when a data path is malformed or points somewhere it cannot go.
  class DataError < Error
    attr_reader :path

    def initialize(message, path: nil)
      super(message)
      @path = path
    end
  end

  # Raised when an expression or catalog function cannot be evaluated.
  class ExpressionError < Error
    attr_reader :expression

    def initialize(message, expression: nil)
      super(message)
      @expression = expression
    end
  end

  # A message asked for a surface state that cannot exist: a surface created
  # twice, or one never created.
  class StateError < Error; end

  # A single problem found while validating a payload. `code` mirrors the
  # upstream SDK's codes so error feedback behaves the same across languages.
  ErrorDetail = Struct.new(:path, :code, :message) do
    def to_s
      "[#{path}] #{message}"
    end
  end

  # Raised when a payload does not satisfy the protocol schema, the catalog
  # schema, or the structural rules layered on top of them.
  class ValidationError < Error
    attr_reader :details

    def initialize(message, details: [])
      super(message)
      @details = details
    end
  end

  # Raised when component ids are duplicated, missing, or dangling.
  class IntegrityError < ValidationError; end

  # Raised when a payload nests deeper than the protocol allows.
  class RecursionError < ValidationError; end

  # Raised when a block of raw model output fails to compile. Carries the
  # parts compiled before the failure, so a caller can still draw what
  # arrived.
  class CompilationError < Error
    attr_reader :raw_content, :partial_results

    def initialize(message, raw_content:, partial_results: [])
      super(message)
      @raw_content = raw_content
      @partial_results = partial_results
    end
  end
end
