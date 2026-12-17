# frozen_string_literal: true

RSpec.describe A2ui::Express::Parser do
  include A2ui::Express

  def parse(source)
    described_class.parse(source)
  end

  def value(source)
    statement = parse("x = #{source}").first
    statement.value
  end

  it "reads assignments to variables and data paths, and bare statements" do
    expect(parse(%(surface("s1")\nroot = Text("Hi")\n$/user/name = "Ada"))).to eq([
      A2ui::Express::Statement.new(A2ui::Express::Call.new("surface", [ "s1" ], {})),
      A2ui::Express::Assignment.new("root", A2ui::Express::Call.new("Text", [ "Hi" ], {})),
      A2ui::Express::Assignment.new("$/user/name", "Ada")
    ])
  end

  it "separates positional and keyword arguments" do
    expect(value(%(Button(label, _, action=Event("go", {id: $/id}))))).to eq(
      A2ui::Express::Call.new("Button", [ A2ui::Express::Variable.new("label"), A2ui::Express::Skipped.new ], {
        "action" => A2ui::Express::Call.new("Event", [ "go", { "id" => A2ui::Express::Path.new("/id") } ], {})
      })
    )
  end

  it "reads checks, system functions and relative paths" do
    expect(value(%([?required, ?length(1, 10), @index(offset=1), $name]))).to eq([
      A2ui::Express::Check.new("required", []),
      A2ui::Express::Check.new("length", [ 1, 10 ]),
      A2ui::Express::Call.new("@index", [], { "offset" => 1 }),
      A2ui::Express::Path.new("name")
    ])
  end

  it "reads every literal" do
    expect(value(%([true, false, null, 42, -1, +3, 3.14, .5, 1., 2.5E+3, "s"]))).to eq(
      [ true, false, nil, 42, -1, 3, 3.14, 0.5, 1.0, 2500.0, "s" ]
    )
  end

  it "keeps integers exact" do
    expect(value("9007199254740993")).to eq(9_007_199_254_740_993)
  end

  it "unescapes only the escapes the specification lists" do
    expect(value('"a\\nb\\t\\"c\\" \\\\ \\d"')).to eq("a\nb\t\"c\" \\ \\d")
  end

  it "leaves raw strings as written and allows newlines in triple-quoted ones" do
    expect(value('r"^\\d+$"')).to eq("^\\d+$")
    expect(value(%(r"""a\\n"b"\n"""))).to eq("a\\n\"b\"\n")
    expect(value(%("""line 1\\nline "2"\n"""))).to eq("line 1\nline \"2\"\n")
  end

  it "drops a line break a model left at either end of a string" do
    expect(value(%("\nHello\n"))).to eq("Hello")
  end

  it "tells keywords from identifiers that start with them" do
    expect(value("[true, trueish, null, nullable, _, _template]")).to eq([
      true, A2ui::Express::Variable.new("trueish"), nil, A2ui::Express::Variable.new("nullable"),
      A2ui::Express::Skipped.new, A2ui::Express::Variable.new("_template")
    ])
  end

  it "accepts Unicode identifiers" do
    expect(parse(%(título = Text("Olá")))).to eq([
      A2ui::Express::Assignment.new("título", A2ui::Express::Call.new("Text", [ "Olá" ], {}))
    ])
  end

  it "ignores comments, semicolons and trailing commas" do
    expect(parse(%(# one\na = Row([b, c,],); // two\n/* three */))).to eq([
      A2ui::Express::Assignment.new("a", A2ui::Express::Call.new("Row", [
        [ A2ui::Express::Variable.new("b"), A2ui::Express::Variable.new("c") ]
      ], {}))
    ])
  end

  it "says where the syntax breaks" do
    expect { parse(%(a = Text("x")\nb = Row([, c]))) }.to raise_error(A2ui::ParseError, /line 2:9: expected an expression, found ','/)
    expect { parse('a = Text("x"') }.to raise_error(A2ui::ParseError, /expected '\)', found end of input/)
    expect { parse("a = ~") }.to raise_error(A2ui::ParseError, /line 1:4: unexpected character "~"/)
  end

  it "refuses a number a double cannot hold" do
    expect { parse("a = 1e999") }.to raise_error(A2ui::ParseError, /out of range/)
  end
end
