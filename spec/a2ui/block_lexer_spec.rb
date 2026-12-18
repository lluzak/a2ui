# frozen_string_literal: true

RSpec.describe A2ui::BlockLexer do
  subject(:lexer) { described_class.new }

  def tokenize(content) = lexer.tokenize(content)

  it "returns prose on its own as a single part with no block" do
    parts = tokenize("Just a sentence.")

    expect(parts.size).to eq(1)
    expect(parts.first.text).to eq("Just a sentence.")
    expect(parts.first.raw).to be_nil
  end

  it "keeps prose and block in the order the model wrote them" do
    parts = tokenize(%(Before <a2ui-json>[{"a": 1}]</a2ui-json> after))

    expect(parts.map(&:text)).to eq([ "Before", "after" ])
    expect(parts.filter_map(&:raw)).to eq([ '[{"a": 1}]' ])
  end

  it "reads several blocks in one response" do
    parts = tokenize(%(<a2ui-json>[{"a": 1}]</a2ui-json> and <a2ui-json>[{"b": 2}]</a2ui-json>))

    expect(parts.filter_map(&:raw)).to eq([ '[{"a": 1}]', '[{"b": 2}]' ])
  end

  # The tag is legal text inside a JSON string, so a naive split would cut the
  # block in half here.
  it "ignores a closing tag inside a string value" do
    content = %(<a2ui-json>[{"text": "use </a2ui-json> to close"}]</a2ui-json>)

    expect(tokenize(content).filter_map(&:raw))
      .to eq([ '[{"text": "use </a2ui-json> to close"}]' ])
  end

  it "ignores a closing tag after an escaped quote" do
    content = %(<a2ui-json>[{"text": "say \\" then </a2ui-json> here"}]</a2ui-json>)

    expect(tokenize(content).first.raw).to include("</a2ui-json> here")
  end

  it "marks a block still being written as unfinished" do
    parts = tokenize(%(Here <a2ui-json>[{"a":))

    expect(parts.last.raw).to eq('[{"a":')
    expect(parts.last).not_to be_final
  end

  it "marks a closed block as finished" do
    expect(tokenize(%(<a2ui-json>[]</a2ui-json>)).first).to be_final
  end

  it "strips a markdown fence a model wrapped the block in" do
    parts = tokenize(%(<a2ui-json>```json\n[{"a": 1}]\n```</a2ui-json>))

    expect(parts.first.raw).to eq('[{"a": 1}]')
  end

  it "accepts attributes on the opening tag" do
    parts = tokenize(%(<a2ui-json version="v0.9.1">[]</a2ui-json>))

    expect(parts.first.raw).to eq("[]")
  end

  it "steps over the format's strings and comments, but not its line comments" do
    express = described_class.for(A2ui::InferenceFormats::Express.new)
    parts = express.tokenize(%(<a2ui>/* </a2ui> */ a = Text("</a2ui>") // done </a2ui> After.))

    expect(parts.map(&:raw)).to eq([ %(/* </a2ui> */ a = Text("</a2ui>") // done), nil ])
    expect(parts.last.text).to eq("After.")
  end
end
