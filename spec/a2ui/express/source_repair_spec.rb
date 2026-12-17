# frozen_string_literal: true

RSpec.describe A2ui::Express::SourceRepair do
  it "turns -- comments into // outside strings" do
    expect(described_class.call(%(root = Text("a -- b") -- note))).to eq(%(root = Text("a -- b") // note))
  end

  it "joins a declared name and a data path split across a line, keeping the line count" do
    source = "root = Column([head\ner])\nheader = Text($/user/\nname)"
    expect(described_class.call(source)).to eq("root = Column([header\n])\nheader = Text($/user/name\n)")
  end
end
