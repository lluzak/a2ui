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

  describe "the bundled examples" do
    it "renders every example the specification ships to surface state" do
      failures = Dir.glob(catalog.examples_glob).sort.filter_map do |path|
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
