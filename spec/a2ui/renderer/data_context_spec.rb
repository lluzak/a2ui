require "a2ui"

RSpec.describe A2ui::Renderer::DataContext do
  subject(:context) { described_class.new(data_model: model, functions: functions) }

  let(:model) do
    A2ui::Renderer::DataModel.new(
      "booking" => { "guests" => 2 },
      "restaurants" => [ { "title" => "The Golden Fork" }, { "title" => "Pizzeria Roma" } ]
    )
  end

  let(:functions) do
    lambda do |name, args, _context|
      raise A2ui::ExpressionError, "unknown" unless name == "upcase"

      args["value"].to_s.upcase
    end
  end

  describe "#resolve" do
    it "passes literals through" do
      expect(context.resolve("Hello")).to eq("Hello")
      expect(context.resolve(7)).to eq(7)
      expect(context.resolve(true)).to be(true)
      expect(context.resolve([ 1, 2 ])).to eq([ 1, 2 ])
      expect(context.resolve(nil)).to be_nil
    end

    it "reads a path binding" do
      expect(context.resolve({ "@path" => "/booking/guests" })).to eq(2)
    end

    it "returns nil for a binding that points nowhere" do
      expect(context.resolve({ "@path" => "/booking/table" })).to be_nil
    end

    it "invokes a function call with resolved arguments" do
      value = { "@call" => "upcase", "args" => { "value" => { "@path" => "/restaurants/0/title" } } }

      expect(context.resolve(value)).to eq("THE GOLDEN FORK")
    end

    it "resolves nested calls from the inside out" do
      value = {
        "@call" => "upcase",
        "args" => { "value" => { "@call" => "upcase", "args" => { "value" => "hi" } } }
      }

      expect(context.resolve(value)).to eq("HI")
    end

    it "leaves an object that is neither a binding nor a call alone" do
      expect(context.resolve({ "primaryColor" => "#333" })).to eq({ "primaryColor" => "#333" })
    end

    it "raises when no function library is configured" do
      bare = described_class.new(data_model: model)

      expect { bare.resolve({ "@call" => "upcase", "args" => {} }) }
        .to raise_error(A2ui::ExpressionError, /No function library is configured/)
    end
  end

  describe "#resolve_text" do
    it "applies the protocol's conversion rules" do
      expect(context.resolve_text({ "@path" => "/booking/guests" })).to eq("2")
      expect(context.resolve_text({ "@path" => "/missing" })).to eq("")
      expect(context.resolve_text({ "@path" => "/booking" })).to eq('{"guests":2}')
    end
  end

  describe "#resolve_path" do
    it "leaves an absolute path alone" do
      expect(context.resolve_path("/a/b")).to eq("/a/b")
    end

    it "resolves a relative path against its scope" do
      scoped = context.nested("/restaurants/0")

      expect(scoped.resolve_path("title")).to eq("/restaurants/0/title")
    end

    it "treats an empty path and a dot as the scope itself" do
      scoped = context.nested("/restaurants/0")

      expect(scoped.resolve_path("")).to eq("/restaurants/0")
      expect(scoped.resolve_path(".")).to eq("/restaurants/0")
    end

    it "does not double the slash at the root" do
      expect(context.resolve_path("title")).to eq("/title")
    end
  end

  describe "#nested" do
    it "gives each list item its own view of the data" do
      first = context.nested("/restaurants/0")
      second = context.nested("/restaurants/1")

      expect(first.resolve({ "@path" => "title" })).to eq("The Golden Fork")
      expect(second.resolve({ "@path" => "title" })).to eq("Pizzeria Roma")
    end

    it "carries the function library into the nested scope" do
      nested = context.nested("/restaurants/0")

      expect(nested.resolve({ "@call" => "upcase", "args" => { "value" => "x" } })).to eq("X")
    end
  end

  describe "#set" do
    it "writes back through the scope, which is how input flows to the model" do
      context.nested("/booking").set("guests", 4)

      expect(model.get("/booking/guests")).to eq(4)
    end
  end

  describe "#resolve_action" do
    it "resolves the bindings in an event context" do
      action = {
        "event" => {
          "name" => "confirm",
          "context" => { "guests" => { "@path" => "/booking/guests" }, "note" => "asap" }
        }
      }

      expect(context.resolve_action(action))
        .to eq({ "event" => { "name" => "confirm", "context" => { "guests" => 2, "note" => "asap" } } })
    end

    it "handles an event with no context" do
      expect(context.resolve_action({ "event" => { "name" => "ping" } }))
        .to eq({ "event" => { "name" => "ping", "context" => {} } })
    end

    it "resolves a client-side function call action" do
      action = { "functionCall" => { "@call" => "upcase", "args" => { "value" => "go" } } }

      expect(context.resolve_action(action)).to eq("GO")
    end
  end
end
