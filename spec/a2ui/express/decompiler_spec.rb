# frozen_string_literal: true

RSpec.describe A2ui::Express::Decompiler do
  let(:catalog) { A2ui.default_format.default_catalog }
  let(:decompiler) { described_class.new(catalog) }
  let(:compiler) { A2ui::Express::Compiler.new(catalog) }

  examples = Dir[File.join(A2ui::Specification::ROOT, "v1_0/catalogs/basic/examples/*.json")]

  it "has the basic catalog's examples to work through" do
    expect(examples.size).to be > 40
  end

  examples.each do |path|
    it "writes #{File.basename(path)} as Express that compiles back to the same surface" do
      written = decompiler.decompile(JSON.parse(File.read(path)).fetch("messages"))
      recompiled = compiler.compile(written)

      expect { catalog.validator.validate!(recompiled) }.not_to raise_error
      expect(decompiler.decompile(recompiled)).to eq(written)
    end
  end

  it "writes a check without the component's own binding or the default message" do
    written = decompiler.decompile(compiler.compile(%(root = TextField("Name", $/name, checks=[?required]))))

    expect(written).to eq(%(root = TextField("Name", $/name, ?required)))
  end

  it "writes integral doubles with a decimal point and tiny ones with an exponent" do
    data = { "version" => "1.0", "updateDataModel" => { "surfaceId" => "s", "path" => "/n", "value" => [ 1500.0, 1.0e-7, 2 ] } }

    expect(decompiler.decompile([ data ])).to eq(%(surface("s")\n$/n = [1500.0, 1e-7, 2]))
  end
end
