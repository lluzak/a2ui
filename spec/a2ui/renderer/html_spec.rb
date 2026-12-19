require "a2ui"

RSpec.describe A2ui::Renderer::Html do
  subject(:renderer) { described_class.new(surface: surface, action_path: action_path) }

  let(:catalog) { A2ui::CatalogConfig.bundled(version: "0.9.1").build(version: "0.9.1") }
  let(:action_path) { "/a2ui/actions" }
  let(:processor) { A2ui::Renderer::MessageProcessor.new(catalogs: [ catalog ]) }
  let(:surface) { processor.surface("s1") }

  def build(components, data: nil)
    messages = [
      { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } }
    ]
    if data
      messages << { "version" => "v0.9.1", "updateDataModel" => { "surfaceId" => "s1", "value" => data } }
    end
    messages << { "version" => "v0.9.1",
                  "updateComponents" => { "surfaceId" => "s1", "components" => components } }

    processor.process(messages)
  end

  def html
    renderer.render.to_s
  end

  describe "#render" do
    it "wraps the surface with its id and catalog, so a host can find it" do
      build([ { "id" => "root", "component" => "Text", "text" => "Hello" } ])

      expect(html).to include('class="a2ui-surface"', 'data-a2ui-surface="s1"')
      expect(html).to include("data-a2ui-catalog=\"#{catalog.catalog_id}\"")
    end

    it "draws text with the element its variant asks for" do
      build([ { "id" => "root", "component" => "Text", "text" => "Title", "variant" => "h2" } ])

      expect(html).to include("<h2 class=\"a2ui-text\" data-a2ui-component=\"root\">Title</h2>")
    end

    it "escapes text, so a payload cannot become script" do
      build([ { "id" => "root", "component" => "Text", "text" => "<script>alert(1)</script>" } ])

      expect(html).not_to include("<script>")
      expect(html).to include("&lt;script&gt;")
    end

    it "escapes a value that arrived through the data model" do
      build(
        [ { "id" => "root", "component" => "Text", "text" => { "path" => "/evil" } } ],
        data: { "evil" => "<img src=x onerror=alert(1)>" }
      )

      expect(html).not_to include("<img src=x")
      expect(html).to include("&lt;img src=x")
    end

    it "draws children in order" do
      build([
        { "id" => "root", "component" => "Column", "children" => %w[one two] },
        { "id" => "one", "component" => "Text", "text" => "First" },
        { "id" => "two", "component" => "Text", "text" => "Second" }
      ])

      expect(html.index("First")).to be < html.index("Second")
    end

    it "sets the layout the payload asked for" do
      build([
        { "id" => "root", "component" => "Row", "children" => [], "justify" => "spaceBetween",
          "align" => "center" }
      ])

      expect(html).to include("flex-direction: row;", "justify-content: space-between;", "align-items: center;")
    end

    it "leaves a placeholder for a component that has not arrived yet" do
      build([ { "id" => "root", "component" => "Column", "children" => %w[later] } ])

      expect(html).to include('class="a2ui-placeholder"', 'data-a2ui-awaiting="later"')
    end

    it "says so in place when a component names a type the catalog lacks" do
      processor.process([
        { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } }
      ])
      surface.components["root"] = A2ui::Renderer::Component.new(id: "root", type: "Carousel")

      expect(html).to include("Unknown component: Carousel")
    end

    it "stops rather than recursing forever when a tree references itself" do
      build([
        { "id" => "root", "component" => "Card", "child" => "loop" },
        { "id" => "loop", "component" => "Card", "child" => "root" }
      ])

      expect(html).to include("Component tree too deep")
    end

    it "draws a list template once per item, each with its own data" do
      build(
        [
          { "id" => "root", "component" => "Column",
            "children" => { "path" => "/restaurants", "componentId" => "card" } },
          { "id" => "card", "component" => "Text", "text" => { "path" => "title" } }
        ],
        data: { "restaurants" => [ { "title" => "Golden Fork" }, { "title" => "Pizzeria Roma" } ] }
      )

      expect(html).to include("Golden Fork", "Pizzeria Roma")
    end
  end

  describe "interaction" do
    let(:components) do
      [
        { "id" => "root", "component" => "Button", "child" => "label",
          "action" => { "event" => { "name" => "book", "context" => { "guests" => { "path" => "/guests" } } } } },
        { "id" => "label", "component" => "Text", "text" => "Book" }
      ]
    end

    it "draws an openUrl action as a link the user opens themselves" do
      build([
        { "id" => "root", "component" => "Button", "child" => "label",
          "action" => { "functionCall" => { "call" => "openUrl", "args" => { "url" => "https://a2ui.org" } } } },
        { "id" => "label", "component" => "Text", "text" => "Docs" }
      ])

      expect(html).to include('href="https://a2ui.org"', 'rel="noopener noreferrer"')
      expect(html).not_to include("<button")
    end

    it "carries the action and its resolved context in the markup" do
      build(components, data: { "guests" => 2 })

      expect(html).to include('data-a2ui-action="book"', 'data-a2ui-source="root"')
      expect(html).to include("data-a2ui-context=\"{&quot;guests&quot;:2}\"")
    end

    it "submits when the surface has somewhere to post to" do
      build(components, data: { "guests" => 2 })

      expect(html).to include('type="submit"')
    end

    it "names the button so the submission says which action fired" do
      build(components, data: { "guests" => 2 })

      expect(html).to include('name="trigger[root]"', 'value="book"')
    end

    it "scopes the action parameter where a host asks it to" do
      build(components, data: { "guests" => 2 })
      scoped = described_class.new(surface: surface, action_path: action_path, action_scope: "did").render.to_s

      expect(scoped).to include('name="did[root]"')
    end

    it "renders a read-only surface when it has nowhere to post" do
      build(components, data: { "guests" => 2 })
      read_only = described_class.new(surface: surface).render.to_s

      expect(read_only).to include('type="button"')
      expect(read_only).not_to include("data-a2ui-action")
      expect(read_only).not_to include("name=\"trigger")
    end

    it "disables a button whose checks failed" do
      build([
        { "id" => "root", "component" => "Button", "child" => "label",
          "action" => { "event" => { "name" => "go", "context" => {} } },
          "checks" => [ { "condition" => { "call" => "required", "args" => { "value" => { "path" => "/name" } } },
                          "message" => "Name required" } ] },
        { "id" => "label", "component" => "Text", "text" => "Go" }
      ])

      expect(html).to include("disabled")
    end
  end

  describe "inputs" do
    it "scopes field names so pointers arrive as one nested parameter" do
      build([ { "id" => "root", "component" => "TextField", "label" => "Email",
                "value" => { "path" => "/email" } } ])
      unscoped = described_class.new(surface: surface, action_path: action_path, field_scope: nil).render.to_s

      expect(unscoped).to include('name="/email"')
    end

    it "names a field after the data path it is bound to" do
      build(
        [ { "id" => "root", "component" => "TextField", "label" => "Email", "value" => { "path" => "/email" } } ],
        data: { "email" => "ada@example.com" }
      )

      expect(html).to include('name="fields[/email]"', 'value="ada@example.com"')
    end

    it "uses the input type the variant asks for" do
      build([ { "id" => "root", "component" => "TextField", "label" => "Secret", "variant" => "obscured" } ])

      expect(html).to include('type="password"')
    end

    it "renders long text as a textarea" do
      build([ { "id" => "root", "component" => "TextField", "label" => "Notes", "variant" => "longText" } ])

      expect(html).to include("<textarea")
    end

    it "checks a checkbox from its bound value" do
      build(
        [ { "id" => "root", "component" => "CheckBox", "label" => "Window seat",
            "value" => { "path" => "/window" } } ],
        data: { "window" => true }
      )

      expect(html).to include('type="checkbox"', "checked")
    end

    it "shows the messages of checks that failed" do
      build([
        { "id" => "root", "component" => "TextField", "label" => "Email",
          "checks" => [ { "condition" => { "call" => "required", "args" => { "value" => { "path" => "/email" } } },
                          "message" => "Email is required" } ] }
      ])

      expect(html).to include('class="a2ui-validation-errors"', "Email is required")
    end

    it "renders a single-choice picker as radios and a multiple as checkboxes" do
      options = [ { "label" => "One", "value" => "1" }, { "label" => "Two", "value" => "2" } ]
      build([ { "id" => "root", "component" => "ChoicePicker", "label" => "Pick",
                "options" => options, "value" => { "path" => "/picked" } } ])

      expect(html).to include('type="radio"', 'name="fields[/picked]"')

      processor.process([ { "version" => "v0.9.1", "updateComponents" => { "surfaceId" => "s1", "components" => [
        { "id" => "root", "component" => "ChoicePicker", "label" => "Pick", "variant" => "multipleSelection",
          "options" => options, "value" => { "path" => "/picked" } }
      ] } } ])

      expect(html).to include('type="checkbox"', 'name="fields[/picked][]"')
    end

    it "marks the options that are selected" do
      options = [ { "label" => "One", "value" => "1" }, { "label" => "Two", "value" => "2" } ]
      build(
        [ { "id" => "root", "component" => "ChoicePicker", "options" => options,
            "value" => { "path" => "/picked" } } ],
        data: { "picked" => [ "2" ] }
      )

      expect(html.scan(/checked="checked"/).size).to eq(1)
      expect(html).to include('value="2" checked')
    end

    it "moves the selection when the agent updates the bound data" do
      options = [ { "label" => "One", "value" => "1" }, { "label" => "Two", "value" => "2" } ]
      build([ { "id" => "root", "component" => "ChoicePicker", "options" => options,
                "value" => { "path" => "/picked" } } ], data: { "picked" => [ "1" ] })

      processor.process([ { "version" => "v0.9.1",
                            "updateDataModel" => { "surfaceId" => "s1", "path" => "/picked", "value" => [ "2" ] } } ])

      expect(html.scan(/checked="checked"/).size).to eq(1)
      expect(html).to include('value="2" checked')
    end

    it "picks the date input type from what the payload enabled" do
      build([ { "id" => "root", "component" => "DateTimeInput", "value" => { "path" => "/when" },
                "enableTime" => true } ])

      expect(html).to include('type="datetime-local"')
    end

    it "gives a date input the value its type accepts, not the full timestamp" do
      build([ { "id" => "root", "component" => "DateTimeInput", "value" => { "path" => "/when" },
                "enableTime" => true } ], data: { "when" => "2026-12-26T20:00:00Z" })

      expect(html).to include('value="2026-12-26T20:00"')
    end

    it "reads the time out of a timestamp for a time-only input" do
      build([ { "id" => "root", "component" => "DateTimeInput", "value" => { "path" => "/when" },
                "enableDate" => false, "enableTime" => true } ], data: { "when" => "2026-12-26T20:00:00Z" })

      expect(html).to include('type="time"', 'value="20:00"')
    end
  end

  describe "every component in the Basic Catalog" do
    it "has a renderer registered" do
      expect(A2ui::Renderer::Html::Components::Default::COMPONENTS.keys).to match_array(catalog.component_names)
    end
  end

  describe "the bundled examples" do
    %w[0.9.1 1.0].each do |version|
      it "renders every v#{version} example the specification ships" do
        example_catalog = A2ui::CatalogConfig.bundled(version: version).build(version: version)

        rendered = example_catalog.example_paths.flat_map do |path|
          document = JSON.parse(File.read(path))
          example_processor = A2ui::Renderer::MessageProcessor.new(catalogs: [ example_catalog ])
          example_processor.process(document["messages"])

          example_processor.surface_list.map do |example_surface|
            described_class.new(surface: example_surface, action_path: action_path).render.to_s
          end
        end

        expect(rendered.size).to eq(43)
        expect(rendered).to all(include("a2ui-surface"))
        expect(rendered.join).not_to include("Unknown component")
      end
    end
  end

  describe "components from several catalogs" do
    let(:catalog) { A2ui::CatalogConfig.bundled(version: "1.0").build(version: "1.0") }
    let(:processor) { A2ui::Renderer::MessageProcessor.new(catalogs: [ catalog, charts_catalog ], validate: false) }
    let(:chart) do
      Class.new(A2ui::Renderer::Html::Component) do
        def render = tag.figure(text_property("caption"), **base_attributes)
      end
    end
    let(:renderer) do
      described_class.new(surface: surface, components: described_class.default_components.merge("Chart" => chart))
    end

    def draw(catalog_id)
      components = [ { "id" => "root", "component" => "Chart", "@catalogId" => catalog_id, "values" => [ 1 ],
                       "caption" => { "@path" => "/title" } } ]
      processor.process({ "version" => "1.0", "createSurface" => {
        "surfaceId" => "s1", "catalogId" => catalog.catalog_id, "dataModel" => { "title" => "Sales" }, "components" => components
      } })
    end

    it "binds a component by the catalog it names" do
      draw(charts_catalog.catalog_id)

      expect(html).to include("Sales")
    end

    it "says so in place when a component names a catalog the surface does not hold" do
      draw("elsewhere")

      expect(html).to include("Unknown component: Chart")
    end
  end

  describe "replacing the components" do
    let(:branded) do
      Class.new(A2ui::Renderer::Html::Component) do
        def render
          tag.strong("branded", class: "brand")
        end
      end
    end
    let(:components) { A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Text" => branded) }

    before { build([ { "id" => "root", "component" => "Text", "text" => "Hello" } ]) }

    it "draws with the components one renderer is given" do
      drawn = described_class.new(surface: surface, components: components).render.to_s

      expect(drawn).to include('<strong class="brand">branded</strong>')
      expect(drawn).not_to include("Hello")
    end

    it "draws with the application's default set when given none" do
      described_class.default_components = components

      expect(html).to include('<strong class="brand">branded</strong>')
    ensure
      described_class.default_components = nil
    end

    it "falls back to the Basic Catalog" do
      expect(described_class.default_components).to be(A2ui::Renderer::Html::Components::Default::COMPONENTS)
    end
  end

  describe "the bundled examples" do
    %w[0.9.1 1.0].each do |version|
      it "draws every v#{version} example with its bindings and calls resolved" do
        bundled = A2ui::CatalogConfig.bundled(version: version).build(version: version)

        leaks = bundled.example_paths.filter_map do |path|
          fresh = A2ui::Renderer::MessageProcessor.new(catalogs: [ bundled ])
          fresh.process(JSON.parse(File.read(path))["messages"])
          drawn = fresh.surface_list.select(&:renderable?).map { |s| described_class.new(surface: s).render.to_s }.join
          found = drawn.scan(/@path|@call|&quot;path&quot;|&quot;call&quot;|\$\{/).uniq

          "#{File.basename(path)}: #{found.join(', ')}" if found.any?
        end

        expect(leaks).to be_empty
      end
    end
  end
end
