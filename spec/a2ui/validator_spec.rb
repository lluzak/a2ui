require "a2ui"

RSpec.describe A2ui::Validator do
  subject(:validator) { catalog.validator }

  let(:version) { "0.9.1" }
  let(:catalog) { A2ui::CatalogConfig.bundled(version: version).build(version: version) }
  let(:protocol_version) { A2ui::Specification.for(version).protocol_version }

  def create_surface(surface_id: "s1")
    {
      "version" => protocol_version,
      "createSurface" => { "surfaceId" => surface_id, "catalogId" => catalog.catalog_id }
    }
  end

  def update_components(components, surface_id: "s1")
    {
      "version" => protocol_version,
      "updateComponents" => { "surfaceId" => surface_id, "components" => components }
    }
  end

  def hello_world
    [
      create_surface,
      update_components([ { "id" => "root", "component" => "Text", "text" => "Hello" } ])
    ]
  end

  describe "#validate!" do
    it "accepts a well-formed payload" do
      expect(validator.validate!(hello_world)).to eq(hello_world)
    end

    it "accepts a single message without a surrounding array" do
      expect(validator.validate!(create_surface)).to eq([ create_surface ])
    end

    it "rejects anything that is not a message or a list of them" do
      expect { validator.validate!("nope") }
        .to raise_error(A2ui::ValidationError, /must be a message or a list of messages/)
    end

    it "reports the missing field rather than a failed union" do
      payload = [ { "version" => protocol_version, "createSurface" => { "surfaceId" => "s1" } } ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::ValidationError) { |error|
          expect(error.details.first.code).to eq("missing_field")
          expect(error.details.first.path).to eq("0.createSurface")
          expect(error.message).to include("catalogId")
        }
    end

    it "rejects an unknown message type and lists the valid ones" do
      payload = [ { "version" => protocol_version, "renderSurface" => {} } ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::ValidationError, /Unknown or disallowed message type "renderSurface".*createSurface/m)
    end

    it "names the unknown component instead of reporting every branch that failed" do
      payload = [ create_surface, update_components([ { "id" => "root", "component" => "Carousel" } ]) ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::ValidationError, /Unknown component "Carousel". This catalog defines: .*Text/)
    end

    it "reports a component's own error rather than every other component's" do
      payload = [
        create_surface,
        update_components([
          { "id" => "root", "component" => "Button", "child" => "root", "action" => { "nonsense" => true } }
        ])
      ]

      details = nil
      expect { validator.validate!(payload) }.to raise_error(A2ui::ValidationError) { |error|
        details = error.details
      }

      expect(details.map(&:message).join).to include("action")
      expect(details.map(&:message).join).not_to include("is not: Text")
    end

    it "rejects a component missing a property the catalog requires" do
      payload = [ create_surface, update_components([ { "id" => "root", "component" => "Text" } ]) ]

      expect { validator.validate!(payload) }.to raise_error(A2ui::ValidationError)
    end

    it "rejects a payload with no root component" do
      payload = [ create_surface, update_components([ { "id" => "greeting", "component" => "Text", "text" => "Hi" } ]) ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::IntegrityError, /Missing root component/)
    end

    it "rejects a reference to a component that was never defined" do
      payload = [
        create_surface,
        update_components([ { "id" => "root", "component" => "Row", "children" => [ "ghost" ] } ])
      ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::IntegrityError, /references non-existent component "ghost" in field "children"/)
    end

    it "rejects two components sharing an id within one message" do
      payload = [
        create_surface,
        update_components([
          { "id" => "root", "component" => "Text", "text" => "one" },
          { "id" => "root", "component" => "Text", "text" => "two" }
        ])
      ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::IntegrityError, /Duplicate component ID: root/)
    end

    it "allows a later message to redefine a component it already sent" do
      payload = [
        create_surface,
        update_components([ { "id" => "root", "component" => "Text", "text" => "before" } ]),
        update_components([ { "id" => "root", "component" => "Text", "text" => "after" } ])
      ]

      expect { validator.validate!(payload) }.not_to raise_error
    end

    it "accepts references the renderer already holds when they are allowed to dangle" do
      payload = [ update_components([ { "id" => "panel", "component" => "Row", "children" => [ "existing" ] } ]) ]

      expect { validator.validate!(payload, allow_dangling_references: true) }.not_to raise_error
    end

    it "accepts a payload without a root when the root is allowed to be missing" do
      payload = [ update_components([ { "id" => "panel", "component" => "Text", "text" => "Hi" } ]) ]

      expect { validator.validate!(payload, allow_missing_root: true) }.not_to raise_error
    end

    it "rejects a malformed data path" do
      payload = [ { "version" => protocol_version,
                    "updateDataModel" => { "surfaceId" => "s1", "path" => "/bad~2path", "value" => 1 } } ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::ValidationError, /Invalid path syntax/)
    end

    it "rejects a payload nested past the global depth limit" do
      deep = (0..A2ui::Constants::MAX_GLOBAL_DEPTH + 2).reduce("leaf") { |inner, _| { "nested" => inner } }
      payload = [ { "version" => protocol_version, "updateDataModel" => { "surfaceId" => "s1", "value" => deep } } ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::RecursionError, /Global recursion limit exceeded/)
    end
  end

  describe "function call limits" do
    it "rejects function calls nested past the limit" do
      deepest = (0..A2ui::Constants::MAX_FUNCTION_CALL_DEPTH + 1).reduce("leaf") do |inner, _|
        { "call" => "concat", "args" => [ inner ] }
      end
      payload = [ { "version" => protocol_version,
                    "updateDataModel" => { "surfaceId" => "s1", "value" => deepest } } ]

      expect { validator.validate!(payload) }
        .to raise_error(A2ui::RecursionError, /function call depth/)
    end

    it "allows function calls within the limit" do
      shallow = { "call" => "concat", "args" => [ { "call" => "upper", "args" => [ "hi" ] } ] }
      payload = [ { "version" => protocol_version,
                    "updateDataModel" => { "surfaceId" => "s1", "value" => shallow } } ]

      expect { validator.validate!(payload) }.not_to raise_error
    end
  end

  describe "#validate" do
    it "returns no details for a valid payload" do
      expect(validator.validate(hello_world)).to be_empty
    end

    it "returns details instead of raising" do
      details = validator.validate([ { "version" => protocol_version, "createSurface" => { "surfaceId" => "s1" } } ])

      expect(details.map(&:code)).to include("missing_field")
    end
  end

  describe "#valid?" do
    it "answers true for a valid payload and false otherwise" do
      expect(validator.valid?(hello_world)).to be(true)
      expect(validator.valid?([ { "version" => protocol_version } ])).to be(false)
    end
  end

  describe "#message_definitions" do
    it "maps each message key to the schema branch describing it" do
      expect(validator.message_definitions).to include(
        "createSurface" => "CreateSurfaceMessage",
        "deleteSurface" => "DeleteSurfaceMessage"
      )
    end

    it "only offers the message types a pruned catalog still allows" do
      pruned = catalog.with_pruning(messages: %w[CreateSurfaceMessage])

      expect(pruned.validator.message_definitions.keys).to eq(%w[createSurface])
    end
  end

  context "with the v1.0 specification" do
    let(:version) { "1.0" }

    it "accepts a payload that uses v1.0 message types" do
      payload = [
        create_surface,
        update_components([ { "id" => "root", "component" => "Text", "text" => "Hello" } ])
      ]

      expect { validator.validate!(payload) }.not_to raise_error
    end

    it "knows about the function-call messages v1.0 added" do
      expect(validator.message_definitions.keys).to include("callRendererFunction", "agentFunctionResponse")
    end
  end

  describe "the bundled examples" do
    %w[0.9.1 1.0].each do |bundled_version|
      it "validates every v#{bundled_version} example shipped with the catalog" do
        example_catalog = A2ui::CatalogConfig.bundled(version: bundled_version).build(version: bundled_version)

        expect { example_catalog.load_examples(validate: true) }.not_to raise_error
      end
    end
  end
end
