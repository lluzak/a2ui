require_relative "lib/a2ui/version"

Gem::Specification.new do |spec|
  spec.name        = "a2ui"
  spec.version     = A2ui::VERSION
  spec.authors     = [ "Easol" ]
  spec.email       = [ "developers@easol.com" ]
  spec.homepage    = "https://github.com/easolhq/a2ui"
  spec.summary     = "A Ruby port of Google's A2UI agent SDK"
  spec.description = "Prompt construction, parsing, validation and server-rendered HTML for the A2UI protocol"
  spec.license     = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage

  spec.files = Dir.chdir(File.expand_path(__dir__)) do
    # The conformance suites are test fixtures, not something a host reads.
    Dir["lib/**/*", "data/**/*", "MIT-LICENSE", "README.md"] - Dir["data/specification/conformance/**/*"]
  end
  spec.require_paths = [ "lib" ]

  spec.add_dependency "actionview", ">= 7.1"
  spec.add_dependency "activesupport", ">= 7.1"
  spec.add_dependency "json", ">= 2.18"
  spec.add_dependency "json_schemer", "~> 2.4"
  spec.add_dependency "money", ">= 6.16", "< 8"
end
