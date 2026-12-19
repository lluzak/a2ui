require "a2ui"

RSpec.describe A2ui::Renderer::MessageProcessor do
  subject(:processor) { described_class.new(catalogs: [ catalog ]) }

  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }
  let(:text_root) { [ { "id" => "root", "component" => "Text", "text" => "Hello" } ] }

  def create_surface(surface_id: "s1", **extra)
    { "version" => "v0.9.1",
      "createSurface" => { "surfaceId" => surface_id, "catalogId" => catalog.catalog_id }.merge(extra) }
  end

  def update_components(components, surface_id: "s1")
    { "version" => "v0.9.1",
      "updateComponents" => { "surfaceId" => surface_id, "components" => components } }
  end

  def update_data_model(surface_id: "s1", **body)
    payload = { "surfaceId" => surface_id }.merge(body.transform_keys(&:to_s))

    { "version" => "v0.9.1", "updateDataModel" => payload }
  end

  describe "#process" do
    it "creates a surface" do
      processor.process([ create_surface ])

      expect(processor.surface("s1")).to be_a(A2ui::Renderer::Surface)
      expect(processor.surface("s1").catalog).to eq(catalog)
    end

    it "returns the surfaces the messages touched, without repeats" do
      touched = processor.process([ create_surface, update_components(text_root) ])

      expect(touched.map(&:id)).to eq(%w[s1])
    end

    it "accepts a single message outside an array" do
      processor.process(create_surface)

      expect(processor.surface("s1")).not_to be_nil
    end

    it "adds components to a surface" do
      processor.process([ create_surface, update_components(text_root) ])

      expect(processor.surface("s1").root.type).to eq("Text")
      expect(processor.surface("s1").root.properties).to eq({ "text" => "Hello" })
    end

    it "keeps components across messages, which is how incremental updates work" do
      processor.process([
        create_surface,
        update_components([ { "id" => "root", "component" => "Column", "children" => %w[greeting] } ]),
        update_components([ { "id" => "greeting", "component" => "Text", "text" => "Hi" } ])
      ])

      expect(processor.surface("s1").components.keys).to eq(%w[root greeting])
    end

    it "updates a component in place when its type has not changed" do
      processor.process([ create_surface, update_components(text_root) ])
      processor.process([ update_components([ { "id" => "root", "component" => "Text", "text" => "Changed" } ]) ])

      expect(processor.surface("s1").root.properties).to eq({ "text" => "Changed" })
    end

    it "replaces a component whose type changed, keeping nothing of the old one" do
      processor.process([ create_surface, update_components(text_root) ])
      processor.process([ update_components([ { "id" => "root", "component" => "Divider" } ]) ])

      expect(processor.surface("s1").root.type).to eq("Divider")
      expect(processor.surface("s1").root.properties).to eq({})
    end

    it "writes the data model" do
      processor.process([
        create_surface,
        update_data_model(path: "/booking", value: { "guests" => 2 })
      ])

      expect(processor.surface("s1").data_model.get("/booking/guests")).to eq(2)
    end

    it "replaces the whole data model when no path is given" do
      processor.process([ create_surface, update_data_model(value: { "a" => 1 }) ])

      expect(processor.surface("s1").data).to eq({ "a" => 1 })
    end

    it "removes a key when the message carries no value" do
      processor.process([
        create_surface,
        update_data_model(value: { "a" => 1, "b" => 2 }),
        update_data_model(path: "/a")
      ])

      expect(processor.surface("s1").data).to eq({ "b" => 2 })
    end

    it "stores an explicit null rather than treating it as a removal" do
      processor.process([
        create_surface,
        update_data_model(value: { "a" => 1 }),
        update_data_model(path: "/a", value: nil)
      ])

      expect(processor.surface("s1").data_model.key?("/a")).to be(true)
      expect(processor.surface("s1").data).to eq({ "a" => nil })
    end

    it "deletes a surface" do
      processor.process([ create_surface, { "version" => "v0.9.1",
                                            "deleteSurface" => { "surfaceId" => "s1" } } ])

      expect(processor.surface("s1")).to be_nil
    end

    it "rejects creating a surface that already exists" do
      processor.process([ create_surface ])

      expect { processor.process([ create_surface ]) }
        .to raise_error(A2ui::StateError, /already exists/)
    end

    it "forgets a surface created by a list that then fails" do
      expect { processor.process([ create_surface, create_surface ]) }.to raise_error(A2ui::StateError)

      expect(processor.surface("s1")).to be_nil
    end

    it "rejects updating a surface that was never created" do
      expect { processor.process([ update_components(text_root) ]) }
        .to raise_error(A2ui::StateError, /must be created before it can be updated/)
    end

    it "rejects a catalog it cannot draw" do
      message = { "version" => "v0.9.1",
                  "createSurface" => { "surfaceId" => "s1", "catalogId" => "example.com:other" } }

      expect { processor.process([ message ]) }
        .to raise_error(A2ui::StateError, /Unknown catalog "example.com:other"/)
    end

    it "rejects a message carrying two instructions" do
      message = {
        "version" => "v0.9.1",
        "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id },
        "deleteSurface" => { "surfaceId" => "s1" }
      }

      expect { processor.process([ message ]) }
        .to raise_error(A2ui::ValidationError, /more than one instruction/)
    end

    it "rejects a message carrying none" do
      expect { processor.process([ { "version" => "v0.9.1" } ]) }
        .to raise_error(A2ui::ValidationError, /carries no instruction/)
    end

    it "rejects a component with no id" do
      expect { processor.process([ create_surface, update_components([ { "component" => "Text", "text" => "x" } ]) ]) }
        .to raise_error(A2ui::Error)
    end

    it "rejects a new component with no type" do
      expect { processor.process([ create_surface, update_components([ { "id" => "root", "text" => "x" } ]) ]) }
        .to raise_error(A2ui::Error)
    end

    it "validates messages against the catalog by default" do
      expect { processor.process([ create_surface, update_components([ { "id" => "root", "component" => "Text" } ]) ]) }
        .to raise_error(A2ui::ValidationError, /text/)
    end

    it "can skip validation for payloads that were checked upstream" do
      trusting = described_class.new(catalogs: [ catalog ], validate: false)
      trusting.process([ create_surface, update_components([ { "id" => "root", "component" => "Text" } ]) ])

      expect(trusting.surface("s1").root.type).to eq("Text")
    end

    it "handles several surfaces at once" do
      processor.process([ create_surface, create_surface(surface_id: "s2") ])

      expect(processor.surface_list.map(&:id)).to eq(%w[s1 s2])
    end
  end

  context "with the v1.0 specification" do
    subject(:processor) { described_class.new(catalogs: [ catalog ]) }

    let(:catalog) { A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0") }

    it "applies the components and data a createSurface carried" do
      message = {
        "version" => "1.0",
        "createSurface" => {
          "surfaceId" => "s1",
          "catalogId" => catalog.catalog_id,
          "dataModel" => { "who" => "world" },
          "components" => [ { "id" => "root", "component" => "Text", "text" => { "@path" => "/who" } } ]
        }
      }

      processor.process([ message ])

      expect(processor.surface("s1").root.type).to eq("Text")
      expect(processor.surface("s1").data_model.get("/who")).to eq("world")
    end
  end

  describe "function calls between agent and renderer (v1.0)" do
    subject(:processor) { described_class.new(catalogs: [ catalog ], functions: functions) }

    # The Basic Catalog lets the agent call none of its functions, so this
    # one declares a function the agent may call.
    let(:catalog) do
      basic = A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0")
      schema = JSON.parse(JSON.generate(basic.catalog_schema))
      schema["functions"]["greet"] = {
        "type" => "object", "returnType" => "string", "allowedCallers" => "agentOnly",
        "properties" => {
          "@call" => { "const" => "greet" },
          "args" => { "type" => "object", "properties" => { "name" => {} }, "unevaluatedProperties" => false }
        },
        "required" => [ "@call", "args" ]
      }
      schema["$defs"]["anyFunction"]["oneOf"] << { "$ref" => "#/functions/greet" }

      A2ui::Catalog.new(version: "1.0", name: "greeting", catalog_schema: schema,
        message_schema: basic.message_schema, common_types_schema: basic.common_types_schema)
    end
    let(:functions) { A2ui::Renderer::Functions.new.register("greet") { |args, _| "Hello, #{args['name']}" } }

    def call(function, args, surface_id: nil)
      body = { "functionCallId" => "c1",
               "callFunction" => { "@call" => function, "catalogId" => catalog.catalog_id, "args" => args } }
      body["surfaceId"] = surface_id if surface_id

      { "version" => "1.0", "callRendererFunction" => body }
    end

    def answer
      processor.take_function_responses.sole.fetch("rendererFunctionResponse")
    end

    it "runs a function the catalog lets the agent call, against the surface's data" do
      processor.process([
        { "version" => "1.0", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id,
                                                   "dataModel" => { "who" => "Ada" } } },
        call("greet", { "name" => { "@path" => "/who" } }, surface_id: "s1")
      ])

      expect(answer).to eq({ "functionCallId" => "c1", "value" => "Hello, Ada" })
    end

    it "resolves against an empty data model when no surface is named" do
      processor.process(call("greet", { "name" => { "@path" => "/who" } }))

      expect(answer["value"]).to eq("Hello, ")
    end

    it "refuses a function the catalog keeps to the renderer, and answers anyway" do
      processor.process(call("formatString", { "value" => "hi" }))

      expect(answer["error"]).to include("code" => "INVALID_FUNCTION_CALL", "message" => a_string_including("formatString"))
    end

    it "refuses a renderer-only function nested in the arguments" do
      processor.process(call("greet", { "name" => { "@call" => "formatString", "args" => { "value" => "x" } } }))

      expect(answer["error"]).to include("code" => "INVALID_FUNCTION_CALL", "message" => a_string_including("formatString"))
    end

    it "refuses a call to a surface that does not exist" do
      processor.process(call("greet", { "name" => "Ada" }, surface_id: "missing"))

      expect(answer["error"]["message"]).to include("missing")
    end

    it "hands responses over once" do
      processor.process(call("greet", { "name" => "Ada" }))
      processor.take_function_responses

      expect(processor.take_function_responses).to be_empty
    end

    it "keeps the agent's answer to a callAgentFunction by call id" do
      processor.process({ "version" => "1.0", "agentFunctionResponse" => { "functionCallId" => "a1", "value" => 42 } })

      expect(processor.agent_function_responses).to eq({ "a1" => { "value" => 42 } })
    end
  end

  describe "a surface drawing on several catalogs (v1.0)" do
    subject(:processor) { described_class.new(catalogs: [ basic, charts_catalog ]) }

    let(:basic) { A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0") }
    let(:gauge) { { "id" => "gauge", "component" => "Gauge", "@catalogId" => charts_catalog.catalog_id, "value" => 0.5 } }

    def create(*components)
      { "version" => "1.0", "createSurface" => { "surfaceId" => "s1", "catalogId" => basic.catalog_id, "components" => components } }
    end

    it "checks each component against the catalog it names" do
      processor.process(create({ "id" => "root", "component" => "Column", "children" => [ "gauge" ] }, gauge))

      expect(processor.surface("s1").component("gauge").type).to eq("Gauge")
    end

    it "does the same for an update to a surface created earlier" do
      processor.process(create({ "id" => "root", "component" => "Column", "children" => [ "gauge" ] }))
      processor.process({ "version" => "1.0", "updateComponents" => { "surfaceId" => "s1", "components" => [ gauge ] } })

      expect(processor.surface("s1").component("gauge").properties["value"]).to eq(0.5)
    end

    it "rejects a component its own catalog does not accept" do
      expect { processor.process(create(gauge.merge("id" => "root", "value" => "half"))) }.to raise_error(A2ui::ValidationError)
    end
  end

  describe "the bundled examples" do
    it "renders every example the specification ships to surface state" do
      failures = catalog.example_paths.filter_map do |path|
        document = JSON.parse(File.read(path))
        fresh = described_class.new(catalogs: [ catalog ])

        begin
          fresh.process(document["messages"])
          nil unless fresh.surface_list.any? { |surface| surface.renderable? }
        rescue A2ui::Error => e
          "#{File.basename(path)}: #{e.class}: #{e.message[0, 120]}"
        end
      end

      expect(failures).to be_empty
    end
  end
end
