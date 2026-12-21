# The Basic Catalog plus one function the agent may call on the renderer:
# currentTime, the host's clock, which a model otherwise has to guess. The
# Basic Catalog lets the agent call none of its own functions.
#
# A2UI_VERSION (1.0 or 0.9.1) and A2UI_INFERENCE (express or json) pick what
# the demo speaks.
module DemoCatalog
  VERSION = ENV.fetch("A2UI_VERSION", "1.0")
  INFERENCE = ENV.fetch("A2UI_INFERENCE", "express")

  CURRENT_TIME = {
    "type" => "object",
    "description" => "The current date and time on the renderer, as an RFC 3339 date-time.",
    "returnType" => "string",
    "allowedCallers" => "rendererOrAgent",
    "properties" => {
      "@call" => { "const" => "currentTime" },
      "args" => { "type" => "object", "unevaluatedProperties" => false }
    },
    "required" => [ "@call", "args" ]
  }.freeze

  FUNCTIONS = A2ui::Renderer::Functions.new.register("currentTime") { |_args, _context| Time.current.iso8601 }

  # Only v1.0 lets an agent call a renderer function, so v0.9.1 gets the
  # Basic Catalog as it is.
  def self.config(version = VERSION)
    basic = A2ui::CatalogConfig.bundled(version: version)
    return basic unless calls?(version)

    schema = JSON.parse(JSON.generate(basic.provider.load))
    schema["functions"]["currentTime"] = CURRENT_TIME
    schema["$defs"]["anyFunction"]["oneOf"] << { "$ref" => "#/functions/currentTime" }

    A2ui::CatalogConfig.from_schema(name: "basic", schema: schema, examples_glob: basic.examples_glob)
  end

  def self.calls?(version = VERSION)
    A2ui::Constants.normalize_version(version) == A2ui::Constants::VERSION_1_0
  end

  def self.format(version: VERSION, inference: INFERENCE)
    A2ui.format(version: version, catalogs: [ config(version) ], inference: inference)
  end

  # One format per inference, built once: a conversation can switch between
  # them to compare what each costs.
  FORMATS = Hash.new { |formats, inference| formats[inference] = format(inference: inference) }
  INFERENCES = %w[express json].freeze

  FORMAT = FORMATS[INFERENCE]
end
