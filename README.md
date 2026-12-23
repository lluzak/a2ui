# a2ui

A Ruby port of Google's [A2UI](https://github.com/a2ui-project/a2ui) protocol.
An agent answers with a user interface instead of prose, and a Rails app draws
it as HTML on the server.

![The demo: an agent asked about restaurants in Lisbon draws a search form, with the source it wrote and the messages it compiled to underneath](docs/demo.png)

The gem does four things:

- It writes the system prompt that teaches a model the component catalog.
- It parses the model's replies, whole or as they stream.
- It validates each payload against the catalog.
- It renders surfaces as HTML and turns form submissions into events for the agent.

It does not call the model. Use any LLM client you like.

It speaks protocol **v1.0** (the default) and **v0.9.1**.

## Installation

The gem is not on RubyGems. Install it from GitHub:

```ruby
gem "a2ui", github: "easolhq/a2ui"
```

It needs Ruby 3.1 and Rails 7.1 or later. Of Rails, it depends only on Action
View and Active Support.

## Quick start

```ruby
format = A2ui.format

# 1. Teach the model.
system_prompt = format.prompt(role: "You plan trips.")

# 2. Read its reply. `text` is the string the model wrote.
messages = format.parser.parse(text).filter_map(&:messages).flatten(1)
prose    = A2ui.prose_in(text, format: format)

# 3. Draw the surfaces.
processor = A2ui::Renderer::MessageProcessor.new(catalogs: format.catalogs)
processor.process(messages)
processor.surface_list.each do |surface|
  A2ui::Renderer::Html.new(surface: surface, action_path: "/a2ui/actions").render
end
```

## Prompting and parsing

### Configuring a format

`A2ui.format` returns a `Format`, which holds the version, the catalogs and the
notation the model writes. Build it once and pass it around.

```ruby
A2ui.format(version: "0.9.1")
A2ui.format(inference: :express)
A2ui.format(catalogs: [ A2ui::CatalogConfig.from_path(name: "shop", path: "config/shop_catalog.json") ])
```

Without `catalogs:` it uses the Basic Catalog from the specification.
`Format#prompt` also takes `workflow:` and `ui:` for extra instructions, and
`components:`, `messages:` and `functions:` to teach only part of a catalog.

### Reading a reply

`Format#parser` returns the reply as a list of parts, each with `text`,
`messages` or both. A reply with no block is the model answering in text, and
parses to that text.

The parser accepts common model mistakes: a Markdown fence in place of the
opening tag, tags written as inline code, a trailing comma or a raw line break
in JSON. `Parser#unwrap` splits a reply into text and raw blocks without
compiling them, and `Parser#wrap` puts them back together.

### Streaming

```ruby
stream = format.stream_parser  # one per reply

# For each chunk the model sends:
stream.process_chunk(chunk).each do |part|
  # part.text is prose, part.messages are ready to process
end

stream.finish      # any trailing text
stream.truncated?  # true when the model stopped inside a block
```

### Rejected payloads

The parser raises an `A2ui::ValidationError` for a payload the catalog refuses,
and an `A2ui::CompilationError` for a block that is unclosed, empty or does not
compile. Turn either into the protocol's own error message, and send that to the
agent as its next turn:

```ruby
event = A2ui::ClientEvent.validation_failed(error, surface_id: "booking-1")
A2ui::ClientEvent::Error.new(event).to_prompt
```

Validation also checks function calls. It refuses a call to a function no
catalog declares. It also refuses a `callRendererFunction` that the renderer
would refuse, either because the agent may not call that function or because the
arguments, nested calls included, do not match it.

### A2UI Express

With `inference: :express` the model writes
[A2UI Express](https://a2ui.org/concepts/inference-formats/) inside `<a2ui>`
tags, instead of JSON inside `<a2ui-json>` tags:

```
<a2ui>
surface("booking-1")
$/guests = 2
guests = TextField("Guests", $/guests)
label = Text("Book")
book = Button(label, "primary", Event("book", {guests: $/guests}))
root = Column([guests, book])
</a2ui>
```

It compiles to the same messages on either protocol version, so validation and
rendering do not change. Upstream measured roughly a third of the output tokens.
The prompt is smaller too, because it lists the catalog as positional signatures.

The stream parser sends a surface as soon as its root arrives, then each
statement as it completes.

Pass the format to `A2ui.prose_in`, `A2ui.payload_in` and `A2ui.surfaces_in`.
Without it they look for JSON tags.

### Several catalogs in one reply

```ruby
catalogs = format.catalogs
format.prompt(role: "...", catalogs: catalogs)
format.parser(catalogs).parse(text)
format.stream_parser(catalogs)
```

A v1.0 reply can draw on more than one catalog. Each component then carries the
`@catalogId` of the catalog that defines it, and `createSurface` names none. In
Express the model writes plain names, and adds `catalogId=` only for a name two
catalogs define. A `MessageProcessor` holding those catalogs draws such a
surface. Give `Html` a renderer class for each component the Basic Catalog does
not define.

## Rendering

### Rebuilding surfaces from history

You do not need to store surfaces. `A2ui.surfaces_in` replays a conversation,
oldest message first, and returns a `MessageProcessor` holding every surface.
Each message must respond to `message_text`.

```ruby
processor = A2ui.surfaces_in(conversation, format: format)
surface   = processor.surface("booking-1")
```

`A2ui.surfaces_for(message, history:, format:)` returns only the surfaces one
message created or changed.

`MessageProcessor#process` takes one message or a list. When a list fails
partway, the processor forgets the surfaces that list created, so the agent can
send the whole payload again. An update that reached an existing surface before
the failure stays applied.

### Drawing a surface and handling its actions

`Html#render` returns the markup without a form around it, so wrap it in one.
No JavaScript is needed.

```erb
<%= form_with url: a2ui_actions_path do %>
  <%= hidden_field_tag :surface, surface.id %>
  <%= A2ui::Renderer::Html.new(surface: surface, action_path: a2ui_actions_path).render %>
<% end %>
```

Without `action_path:` the buttons send nothing, which suits a read-only view.

Each input is named after the JSON pointer it is bound to (`fields[/guests]`).
Each action button submits its component and event (`trigger[book]=book`). In the
controller:

```ruby
surface.apply_fields(params.fetch(:fields, {}).permit!.to_h)
component_id, action_name = params.require(:trigger).permit!.to_h.first

event  = surface.action_event(component_id: component_id, action_name: action_name)
prompt = format.client_events.parse(event).to_prompt  # the agent's next turn
```

Apply the fields first, so the event carries what the user typed. `action_event`
builds the event from what the agent declared, never from what the browser sent.

### URLs

A button whose action is `openUrl` renders as a link that opens in a new tab.
URLs follow the specification's security policy:

- `openUrl` takes an absolute `http`, `https`, `mailto` or `tel` URL.
- An image, video or audio source may be an `http` or `https` URL, a relative
  one, or a `data:` URL of its own kind other than SVG.

The renderer blocks anything else, and draws a media component without its source.

### Function calls (v1.0)

The agent can ask the renderer to run a catalog function with
`callRendererFunction`. `MessageProcessor` runs it only if the catalog marks the
function `agentOnly` or `rendererOrAgent`. The Basic Catalog marks none, so
declare your own in a catalog and register its implementation:

```ruby
functions = A2ui::Renderer::Functions.new
  .register("currentTime") { |_args, _context| Time.current.iso8601 }

processor = A2ui::Renderer::MessageProcessor.new(catalogs: format.catalogs, functions: functions)
processor.process(messages)

processor.take_function_responses.each do |response|
  format.client_events.parse(response).to_prompt  # the agent's next turn
end
```

The processor answers every call, refusals included. `take_function_responses`
hands each answer over once. `A2ui.surfaces_in` does not run calls again when it
replays history, so process each new reply as it arrives and take its answers
then.

`processor.agent_function_responses` keeps the agent's `agentFunctionResponse`
replies, keyed by call id.

`spec/dummy/app/models/demo_catalog.rb` declares `currentTime` in full.

## Styling and custom components

Every default component carries an `a2ui-<name>` class, so a stylesheet may be all
you need. The demo gets its whole look from `spec/dummy/public/demo.css`.

To change the markup, subclass `A2ui::Renderer::Html::Component`, or one of the
defaults in `A2ui::Renderer::Html::Components::Default`:

```ruby
class BrandedButton < A2ui::Renderer::Html::Component
  def render
    tag.button(child_html, class: "btn btn-primary", **action_attributes)
  end
end
```

Install the set once at boot:

```ruby
A2ui::Renderer::Html.default_components =
  A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Button" => BrandedButton)
```

or pass `components:` to a single `Html.new`.

## Demo

```sh
bundle install
echo "OPENROUTER_API_KEY=..." > .env   # optional
bin/dummy
```

Open <http://localhost:3000>. Without a key the agent replays an example from the
specification.

- `/` is a chat with a [RubyLLM](https://rubyllm.com) agent that draws surfaces
  and calls tools when you submit one. Under each surface you see what the agent
  wrote and the messages it compiled to. You can switch between Express and JSON
  mid-chat and compare the tokens and cost the provider billed for each.
- `/gallery` draws the demo's component set and every example the specification
  ships.

| Variable | Default | Purpose |
| --- | --- | --- |
| `OPENROUTER_API_KEY` | none | Key for OpenRouter |
| `ANTHROPIC_API_KEY` | none | Key for Anthropic, with `A2UI_PROVIDER=anthropic` |
| `A2UI_PROVIDER` | `openrouter` | RubyLLM provider |
| `A2UI_MODEL` | `deepseek/deepseek-v4.1-flash` | Model id, as the provider names it |
| `A2UI_INFERENCE` | `express` | `express` or `json` |
| `A2UI_VERSION` | `1.0` | `1.0` or `0.9.1` |

## Development

```sh
bundle exec rspec
bundle exec rubocop
```

`data/specification/` is a copy of the upstream specification. Do not edit it by
hand. Refresh it with `rake specification:refresh`, or
`rake "specification:refresh[ref]"` for a given branch, tag or commit.

## License

[MIT](MIT-LICENSE). The specification under `data/specification/` keeps its own
[license](data/specification/LICENSE).
