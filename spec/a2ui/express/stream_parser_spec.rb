# frozen_string_literal: true

RSpec.describe A2ui::Express::StreamParser do
  subject(:stream) { A2ui.format(inference: :express).stream_parser }

  def messages(parts) = parts.filter_map(&:messages).flatten(1)

  it "draws a surface top-down as its statements arrive, typing its text in" do
    first = stream.process_chunk("Here. <a2ui>\nsurface(\"s\")\nroot = Column([title])\ntitle = Text(\"Hel")
    second = stream.process_chunk("lo\")\n</a2ui> Done.")

    expect(first.first.text).to eq("Here.")
    expect(messages(first).first["createSurface"]["components"].map { |c| c["id"] }).to eq(%w[root title])
    expect(messages(first).first["createSurface"]["components"].last["text"]).to eq("Hel")
    expect(messages(second).sole["updateComponents"]["components"].sole["text"]).to eq("Hello")
    expect(second.last.text).to eq("Done.")
  end

  it "validates the surface at the close tag" do
    stream.process_chunk("<a2ui>\nsurface(\"s\")\nroot = Card(missing)\n")

    expect { stream.process_chunk("</a2ui>") }.to raise_error(A2ui::ValidationError, /missing/)
  end

  it "says when the response stopped inside a block" do
    stream.process_chunk("<a2ui>\nsurface(\"s\")\nroot = Text(\"Hi\")\n")

    expect(stream).to be_truncated
    expect { stream.finish }.to raise_error(A2ui::ParseError, /ended inside/)
  end
end
