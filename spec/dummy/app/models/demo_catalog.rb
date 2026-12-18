# The Basic Catalog plus one function the agent may call on the renderer:
# currentTime, the host's clock, which a model otherwise has to guess. The
# Basic Catalog lets the agent call none of its own functions.
module DemoCatalog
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

  def self.config
    basic = A2ui::CatalogConfig.bundled(version: "1.0")
    schema = JSON.parse(JSON.generate(basic.provider.load))
    schema["functions"]["currentTime"] = CURRENT_TIME
    schema["$defs"]["anyFunction"]["oneOf"] << { "$ref" => "#/functions/currentTime" }

    A2ui::CatalogConfig.from_schema(name: "basic", schema: schema, examples_glob: basic.examples_glob)
  end

  FORMAT = A2ui.format(catalogs: [ config ], inference: :express)
end
