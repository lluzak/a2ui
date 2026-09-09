# frozen_string_literal: true

module A2ui
  # Base error for everything raised by the A2UI port.
  class Error < StandardError; end

  # Raised when a catalog or protocol version cannot be resolved or configured.
  class CatalogError < Error; end

  # Raised when raw model output cannot be turned into an A2UI payload.
  class ParseError < Error; end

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
end
