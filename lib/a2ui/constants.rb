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
    DEFAULT_VERSION = VERSION_1_0

    # Where each version's bundled assets live, relative to
    # data/specification, and what the protocol calls its message
    # schemas in that version.
    SPECIFICATIONS = {
      VERSION_0_9_1 => {
        directory: "v0_9_1",
        protocol_version: "v0.9.1",
        reserved_prefix: "",
        agent_to_renderer: "json/server_to_client.json",
        renderer_to_agent: "json/client_to_server.json",
        common_types: "json/common_types.json"
      }.freeze,
      VERSION_1_0 => {
        directory: "v1_0",
        protocol_version: "1.0",
        reserved_prefix: "@",
        agent_to_renderer: "json/agent_to_renderer.json",
        renderer_to_agent: "json/renderer_to_agent.json",
        common_types: "json/common_types.json"
      }.freeze
    }.freeze

    # Catalog document keys.
    CATALOG_ID_KEY = "catalogId"
    CATALOG_COMPONENTS_KEY = "components"
    INLINE_CATALOG_NAME = "inline"

    # Tags a model wraps an A2UI payload in when it writes one inline.
    OPEN_TAG = "<a2ui-json>"
    CLOSE_TAG = "</a2ui-json>"

    # Markers around the schemas in a system prompt, so a model can see where
    # they start and stop.
    SCHEMA_BLOCK_START = "---BEGIN A2UI JSON SCHEMA---"
    SCHEMA_BLOCK_END = "---END A2UI JSON SCHEMA---"

    # How a model is told to deliver a payload it writes into its own reply.
    # The date rule is here because the schemas say "ISO 8601" while the
    # checker enforces RFC 3339, and models write the difference.
    DEFAULT_WORKFLOW_RULES = <<~RULES
      The generated response MUST follow these rules:
      - The response can contain one or more A2UI JSON blocks.
      - Each A2UI JSON block MUST be wrapped in `#{OPEN_TAG}` and `#{CLOSE_TAG}` tags.
      - Between or around these blocks, you can provide conversational text.
      - The JSON part MUST be a single, raw JSON object (usually a list of A2UI messages) and MUST validate against the provided A2UI JSON SCHEMA.
      - A value the schema types as a date, time or date-time is checked against
        RFC 3339, which is stricter than ISO 8601: write "2026-08-28" for a date,
        "19:00:00Z" for a time, and "2026-08-28T19:00:00Z" for a date-time. Seconds
        and the offset are not optional.
      - Top-Down Component Ordering: Within the `components` list of a message:
          - The 'root' component MUST be the FIRST element.
          - Parent components MUST appear before their child components.
          This specific ordering allows the streaming parser to yield and render the UI incrementally as it arrives.
    RULES

    # String-valued keys a half-written payload can be cut inside without the
    # result meaning something different. Structural keys (id, surfaceId,
    # path) are excluded on purpose: healing those would bind data to the
    # wrong place.
    DEFAULT_CUTTABLE_KEYS = %w[
      literalString
      valueString
      label
      hint
      caption
      altText
      text
    ].freeze

    # The component tree's root, which every surface must define.
    ROOT_ID = "root"

    SURFACE_ID_KEY = "surfaceId"

    # Agent-to-renderer message keys.
    CREATE_SURFACE_KEY = "createSurface"
    UPDATE_COMPONENTS_KEY = "updateComponents"

    UPDATE_DATA_MODEL_KEY = "updateDataModel"
    DELETE_SURFACE_KEY = "deleteSurface"
    CALL_RENDERER_FUNCTION_KEY = "callRendererFunction"
    AGENT_FUNCTION_RESPONSE_KEY = "agentFunctionResponse"

    # Every message key either version defines. v1.0 adds the last two.
    MESSAGE_KEYS = [
      CREATE_SURFACE_KEY,
      UPDATE_COMPONENTS_KEY,
      UPDATE_DATA_MODEL_KEY,
      DELETE_SURFACE_KEY,
      CALL_RENDERER_FUNCTION_KEY,
      AGENT_FUNCTION_RESPONSE_KEY
    ].freeze

    # Where a client declares what it can draw, in request metadata.
    CLIENT_CAPABILITIES_KEY = "a2uiClientCapabilities"
    SUPPORTED_CATALOG_IDS_KEY = "supportedCatalogIds"
    INLINE_CATALOGS_KEY = "inlineCatalogs"

    # Renderer-to-agent message keys. The function call is v1.0 only.
    ACTION_KEY = "action"
    ERROR_KEY = "error"
    CALL_AGENT_FUNCTION_KEY = "callAgentFunction"
    RENDERER_FUNCTION_RESPONSE_KEY = "rendererFunctionResponse"

    # Who a v1.0 catalog function may be called by. Unset means rendererOnly.
    AGENT_CALLERS = %w[agentOnly rendererOrAgent].freeze

    # Messages whose bodies carry a components list. createSurface does so in
    # v1.0 but not v0.9.1; reading both costs nothing and misses nothing.
    COMPONENT_CARRYING_KEYS = [ CREATE_SURFACE_KEY, UPDATE_COMPONENTS_KEY ].freeze

    # Nesting limits, so a cyclic or runaway payload is refused rather than
    # recursed into.
    MAX_GLOBAL_DEPTH = 100
    MAX_FUNCTION_CALL_DEPTH = 10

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
