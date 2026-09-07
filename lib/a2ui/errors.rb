# frozen_string_literal: true

module A2ui
  # Base error for everything raised by the A2UI port.
  class Error < StandardError; end

  # Raised when a catalog or protocol version cannot be resolved or configured.
  class CatalogError < Error; end
end
