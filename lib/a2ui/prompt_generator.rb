# frozen_string_literal: true

module A2ui
  # Assembles the system prompt that teaches a model to speak A2UI.
  #
  # The order is deliberate: who the agent is, then the rules of the format,
  # then any UI direction, then the catalog's own guidance, then the schemas,
  # and examples last. Models weight the start and end of a long prompt most
  # heavily, so the role leads and the worked examples close.
  class PromptGenerator
    # @param catalogs [Catalog, Array<Catalog>] several when the agent may
    #   draw on more than one in a reply
    # @param inference [#compile] the notation the model is taught
    def initialize(catalogs, inference: InferenceFormats::Json.new)
      @catalogs = catalogs.is_a?(Array) ? catalogs : [ catalogs ]
      @inference = inference
    end

    attr_reader :catalogs, :inference

    # @return [Catalog, Array<Catalog>] what the format is asked to teach
    def catalog
      catalogs.one? ? catalogs.first : catalogs
    end

    # @param role [String] what this agent is for
    # @param workflow [String] extra rules about when and how to render
    # @param ui [String] direction about look, tone or layout
    # @param include_schema [Boolean] embed the catalog and protocol schemas
    # @param include_examples [Boolean] embed the catalog's few-shot examples
    # @param validate_examples [Boolean] validate those examples as they load
    # @return [String]
    def generate(role:, workflow: "", ui: "", include_schema: true,
      include_examples: false, validate_examples: false)
      sections = [ role.to_s.strip ]

      sections << "## Workflow Description:\n#{workflow_rules(workflow)}"
      sections << "## UI Description:\n#{ui.strip}" unless ui.to_s.strip.empty?

      instructions = inference.catalog_instructions(catalog)
      sections << "## Catalog Rules:\n#{instructions}" unless instructions.empty?

      sections << inference.catalog_section(catalog) if include_schema

      if include_examples
        examples = inference.examples(catalog, validate: validate_examples)
        sections << "### Examples:\n#{examples}" unless examples.empty?
      end

      sections.reject(&:empty?).join("\n\n")
    end

    private

    def workflow_rules(workflow)
      rules = inference.workflow_rules(catalog).strip
      extra = workflow.to_s.strip

      extra.empty? ? rules : "#{rules}\n#{extra}"
    end
  end
end
