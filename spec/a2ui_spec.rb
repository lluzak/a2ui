# frozen_string_literal: true

RSpec.describe A2ui do
  let(:catalog_id) { described_class.default_format.default_catalog.catalog_id }

  def reply(text) = Struct.new(:message_text).new(text)

  def payload(components = [ { "id" => "root", "component" => "Text", "text" => "hi" } ])
    [
      { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s", "catalogId" => catalog_id } },
      { "version" => "v0.9.1", "updateComponents" => { "surfaceId" => "s", "components" => components } }
    ]
  end

  def wrapped(messages) = "Here. #{A2ui::Constants::OPEN_TAG}#{JSON.generate(messages)}#{A2ui::Constants::CLOSE_TAG}"

  describe ".format" do
    it "configures a version" do
      expect(described_class.format(version: "1.0").protocol_version).to eq("v1.0")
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
end
