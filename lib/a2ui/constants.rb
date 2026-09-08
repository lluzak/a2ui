# frozen_string_literal: true

module A2ui
  # Protocol constants shared across the A2UI port.
  #
  # Only the v0.9.1 production release and the v1.0 specification are
  # supported; the earlier drafts of the protocol are deliberately absent.
  module Constants
    VERSION_0_9_1 = "0.9.1"
    VERSION_1_0 = "1.0"

    SUPPORTED_VERSIONS = [ VERSION_0_9_1, VERSION_1_0 ].freeze
    DEFAULT_VERSION = VERSION_0_9_1

    # Where each version's bundled assets live, relative to
    # data/specification, and what the protocol calls its message
    # schemas in that version.
    SPECIFICATIONS = {
      VERSION_0_9_1 => {
        directory: "v0_9_1",
        protocol_version: "v0.9.1",
        agent_to_renderer: "json/server_to_client.json",
        renderer_to_agent: "json/client_to_server.json",
        common_types: "json/common_types.json"
      }.freeze,
      VERSION_1_0 => {
        directory: "v1_0",
        protocol_version: "v1.0",
        agent_to_renderer: "json/agent_to_renderer.json",
        renderer_to_agent: "json/renderer_to_agent.json",
        common_types: "json/common_types.json"
      }.freeze
    }.freeze

    # The key a catalog document lists its components under.
    CATALOG_COMPONENTS_KEY = "components"

    # @param version [String] "1.0" or "v1.0", either way
    # @return [String] the key SPECIFICATIONS is under
    # @raise [CatalogError] when the version is not one of the two supported
    def self.normalize_version(version)
      normalized = version.to_s.strip.delete_prefix("v")
      return normalized if SPECIFICATIONS.key?(normalized)

      raise CatalogError,
        "Unknown A2UI specification version: #{version.inspect}. " \
        "Supported versions: #{SUPPORTED_VERSIONS.join(', ')}."
    end
  end
end
