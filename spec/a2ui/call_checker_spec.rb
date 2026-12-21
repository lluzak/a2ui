# frozen_string_literal: true

RSpec.describe A2ui::CallChecker do
  subject(:checker) { described_class.new([ catalog ]) }

  # The Basic Catalog lets the agent call none of its functions, so this one
  # declares a function the agent may call.
  let(:catalog) do
    basic = A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0")
    schema = JSON.parse(JSON.generate(basic.catalog_schema))
    schema["functions"]["greet"] = {
      "type" => "object", "allowedCallers" => "agentOnly",
      "properties" => {
        "@call" => { "const" => "greet" },
        "args" => { "type" => "object", "properties" => { "name" => {} }, "unevaluatedProperties" => false }
      },
      "required" => [ "@call", "args" ]
    }

    A2ui::Catalog.new(version: "1.0", name: "greeting", catalog_schema: schema,
      message_schema: basic.message_schema, common_types_schema: basic.common_types_schema)
  end

  def call(function, args = {}, surface_id: nil)
    body = { "functionCallId" => "c1",
             "callFunction" => { "@call" => function, "catalogId" => catalog.catalog_id, "args" => args } }
    body["surfaceId"] = surface_id if surface_id

    { "version" => "1.0", "callRendererFunction" => body }
  end

  def surface(key, id)
    { "version" => "1.0", key => { "surfaceId" => id, "catalogId" => catalog.catalog_id } }
  end

  it "accepts a function the catalog lets the agent call" do
    expect { checker.check!([ call("greet", { "name" => { "@path" => "/who" } }) ]) }.not_to raise_error
  end

  it "refuses a function kept to the renderer" do
    expect { checker.check!([ call("formatString") ]) }.to raise_error(A2ui::ValidationError, /formatString.*rendererOnly/)
  end

  it "refuses a function that needs a user activation" do
    catalog.catalog_schema["functions"]["openUrl"]["allowedCallers"] = "rendererOrAgent"

    expect { checker.check!([ call("openUrl") ]) }.to raise_error(A2ui::ValidationError, /user activation/)
  end

  it "refuses a renderer-only function nested in the arguments" do
    nested = { "@call" => "formatString", "args" => { "value" => "x" } }

    expect { checker.check!([ call("greet", { "name" => [ nested ] }) ]) }
      .to raise_error(A2ui::ValidationError, /holds a call to "formatString"/)
  end

  it "checks a nested call's arguments against its function, where the schema leaves the argument untyped" do
    nested = ->(args) { call("greet", { "name" => { "@call" => "greet", "args" => args } }) }

    expect { checker.check!([ nested.call({ "name" => "Ada" }) ]) }.not_to raise_error
    expect { checker.check!([ nested.call({ "volume" => 11 }) ]) }
      .to raise_error(A2ui::ValidationError, /does not match its arguments.*volume/)
  end

  it "refuses @index, which has no value outside a list template" do
    expect { checker.check!([ call("greet", { "name" => { "@call" => "@index" } }) ]) }
      .to raise_error(A2ui::ValidationError, /@index/)
  end

  it "refuses a directive the renderer does not know, and leaves an escaped key alone" do
    expect { checker.check!([ call("greet", { "name" => { "@bogus" => 1 } }) ]) }.to raise_error(A2ui::ValidationError, /@bogus/)
    expect { checker.check!([ call("greet", { "name" => { "@@bogus" => 1 } }) ]) }.not_to raise_error
  end

  it "refuses a surface deleted before the call, or created only after it" do
    deleted = [ surface("createSurface", "s"), surface("deleteSurface", "s"), call("greet", surface_id: "s") ]
    later = [ call("greet", surface_id: "s"), surface("createSurface", "s") ]

    expect { checker.check!(deleted) }.to raise_error(A2ui::ValidationError, /does not exist/)
    expect { checker.check!(later) }.to raise_error(A2ui::ValidationError, /does not exist/)
  end

  it "accepts a surface the payload never creates, which an earlier reply may have" do
    expect { checker.check!([ call("greet", surface_id: "s") ]) }.not_to raise_error
  end

  it "refuses a call to an undeclared function where the catalog leaves a property untyped" do
    components = [ { "id" => "root", "component" => "Text", "text" => { "@call" => "summonDragon" } } ]
    message = { "version" => "1.0", "updateComponents" => { "surfaceId" => "s", "components" => components } }

    expect { checker.check!([ message ]) }.to raise_error(A2ui::ValidationError, /summonDragon/)
  end
end
