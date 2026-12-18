# frozen_string_literal: true

RSpec.describe A2ui do
  let(:catalog_id) { described_class.default_format.default_catalog.catalog_id }

  def reply(text) = Struct.new(:message_text).new(text)

  def payload(components = [ { "id" => "root", "component" => "Text", "text" => "hi" } ])
    [
      { "version" => "1.0", "createSurface" => { "surfaceId" => "s", "catalogId" => catalog_id } },
      { "version" => "1.0", "updateComponents" => { "surfaceId" => "s", "components" => components } }
    ]
  end

  def wrapped(messages) = "Here. #{A2ui::Constants::OPEN_TAG}#{JSON.generate(messages)}#{A2ui::Constants::CLOSE_TAG}"

  describe ".format" do
    it "configures a version" do
      expect(described_class.format(version: "1.0").protocol_version).to eq("1.0")
    end
  end

  describe ".default_format" do
    it "is built once" do
      expect(described_class.default_format).to be(described_class.default_format)
    end
  end

  describe ".prose_in" do
    it "takes the A2UI blocks out of a reply" do
      expect(described_class.prose_in(wrapped(payload))).to eq("Here.")
    end

    it "leaves plain text alone" do
      expect(described_class.prose_in("Just words.")).to eq("Just words.")
    end

    it "copes with content that is not a string" do
      expect(described_class.prose_in(nil)).to eq("")
    end
  end

  describe ".capabilities_in" do
    let(:capabilities) { { "supportedCatalogIds" => [ "x" ] } }

    it "reads them from request metadata, whichever key type it uses" do
      expect(described_class.capabilities_in({ "a2uiClientCapabilities" => capabilities })).to eq(capabilities)
      expect(described_class.capabilities_in({ a2uiClientCapabilities: capabilities })).to eq(capabilities)
    end

    it "returns nil when there is no metadata" do
      expect(described_class.capabilities_in(nil)).to be_nil
    end
  end

  describe ".payload_in" do
    it "finds the payload an agent wrote into its reply" do
      expect(described_class.payload_in(reply(wrapped(payload))).size).to eq(2)
    end

    it "returns nil for a reply with no payload" do
      expect(described_class.payload_in(reply("Just words."))).to be_nil
    end

    it "returns nil for anything that does not carry text" do
      expect(described_class.payload_in(Object.new)).to be_nil
    end

    # Deliberately quiet: this answers "does this message carry a surface",
    # and a caller that needs the reason parses with Format#parser.
    it "returns nil, not an error, for a payload that fails validation" do
      broken = payload([ { "id" => "root", "component" => "Carousel" } ])

      expect(described_class.payload_in(reply(wrapped(broken)), format: described_class.default_format)).to be_nil
    end
  end

  describe "with the Express format" do
    let(:format) { described_class.format(inference: :express) }
    let(:text) { %(Here. <a2ui>\nsurface("s")\nroot = Text("hi")\n</a2ui>) }

    it "finds the prose and the payload" do
      expect(described_class.prose_in(text, format: format)).to eq("Here.")
      expect(described_class.payload_in(reply(text), format: format).first["createSurface"]["components"].size).to eq(1)
    end

    it "draws the surface" do
      surface = described_class.surfaces_in([ reply(text) ], format: format).surface("s")

      expect(surface.root.properties["text"]).to eq("hi")
    end
  end

  describe ".surfaces_in" do
    def update(text) = { "version" => "1.0", "updateComponents" => {
      "surfaceId" => "s", "components" => [ { "id" => "root", "component" => "Text", "text" => text } ]
    } }

    let(:first) { reply(wrapped(payload)) }
    let(:second) { reply(wrapped([ update("later") ])) }
    let(:history) { [ first, reply("Just words."), second ] }

    it "replays every payload, in order, into surfaces" do
      surface = described_class.surfaces_in(history).surface("s")

      expect(surface.root.properties["text"]).to eq("later")
    end

    it "stops at a message, to show the surface as it stood then" do
      surface = described_class.surfaces_in(history, up_to: first).surface("s")

      expect(surface.root.properties["text"]).to eq("hi")
    end

    it "hands the functions it is given to the surfaces it rebuilds" do
      functions = A2ui::Renderer::Functions.new

      expect(described_class.surfaces_in(history, functions: functions).functions).to be(functions)
    end

    it "does not run the agent's function calls again" do
      call = { "version" => "1.0", "callRendererFunction" => { "functionCallId" => "c1",
        "callFunction" => { "@call" => "formatString", "catalogId" => catalog_id, "args" => { "value" => "hi" } } } }

      expect(described_class.surfaces_in([ reply(wrapped([ call ])) ]).take_function_responses).to be_empty
    end
  end

  describe ".surfaces_for" do
    let(:first) { reply(wrapped(payload)) }
    let(:history) { [ first, reply("Just words.") ] }

    it "returns the surfaces a message touched" do
      expect(described_class.surfaces_for(first, history: history).map(&:id)).to eq([ "s" ])
    end

    it "returns none for a message with no payload" do
      expect(described_class.surfaces_for(history.last, history: history)).to eq([])
    end
  end
end
