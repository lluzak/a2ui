# a2ui

A Ruby port of Google's [A2UI](https://github.com/google/A2UI): an agent answers
with a user interface instead of prose, and a Rails host draws it as HTML.

Protocol versions **v1.0** (the default) and **v0.9.1**. The specification is vendored under
`data/specification/`; refresh it with `rake specification:refresh`.

## The agent half

```ruby
format = A2ui.format  # v1.0; pass version: "0.9.1" for the older protocol

# Teach the model the catalog and the protocol rules.
system_prompt = format.prompt(role: "You plan trips.")

# Pull the payload back out of what it wrote, validated against the catalog.
messages = A2ui.payload_in(reply, format: format)  # reply answers #message_text
prose    = A2ui.prose_in(reply.message_text)
```

`Format#parser` and `Format#stream_parser` say why a payload was rejected: a
`ValidationError` for one the catalog refuses, a `CompilationError` for a block
that is unclosed, empty or does not compile. `A2ui::ClientEvent.validation_failed`
turns either into the protocol error an agent can correct:

```ruby
event = A2ui::ClientEvent.validation_failed(error, surface_id: "booking-1")
A2ui::ClientEvent::Error.new(event).to_prompt  # the agent's next turn
```

A reply with no block is the model answering in text, and parses to that text.
The parser forgives what models get wrong: a Markdown fence in place of the
opening tag, tags written as inline code, a trailing comma or a raw line break
in JSON. `Parser#unwrap` splits a reply into text and raw blocks without
compiling them, and `Parser#wrap` puts them back together.

Validation also checks function calls. A call to a function no catalog
declares is refused, and so is a `callRendererFunction` the renderer would
refuse: one for a function the agent may not call, or whose arguments, nested
calls included, do not match the function.

### A2UI Express

```ruby
format = A2ui.format(inference: :express)
```

The model writes [A2UI Express](https://a2ui.org/concepts/inference-formats/)
inside `<a2ui>` tags instead of JSON inside `<a2ui-json>` tags. It compiles to
the same messages, v1.0 or v0.9.1, so validation and rendering are unchanged. Upstream
measured roughly a third of the output tokens. The prompt is smaller too: the
catalog appears as positional signatures, and its examples are written in Express.
Pass the format to `A2ui.prose_in` and `A2ui.payload_in` so they look for
Express tags. `Format#stream_parser` sends a surface as soon as its root
arrives, then each statement as it completes. The demo answers in Express.

### Several catalogs in one reply

```ruby
catalogs = format.catalogs
format.prompt(role: "...", catalogs: catalogs)
format.parser(catalogs).parse(reply)
format.stream_parser(catalogs)
```

A v1.0 reply can draw on more than one catalog. Each component then carries the
`@catalogId` of the catalog that defines it, and `createSurface` names none. In
Express the model writes plain names, and adds `catalogId=` only for a name two
catalogs define. A `MessageProcessor` holding those catalogs draws such a surface;
give `Html` a renderer class for each component the Basic Catalog does not define.

## The renderer half

```ruby
processor = A2ui.surfaces_in(conversation)  # every message, oldest first

A2ui::Renderer::Html.new(
  surface: processor.surface("booking-1"),
  action_path: "/a2ui/actions"
).render
```

A surface posts back as an ordinary form, with no JavaScript needed. Inputs are named
after the JSON pointer they are bound to (`fields[/guests]`), and each action button
submits its component and event (`trigger[book-button]=book`). On the server:

```ruby
surface.apply_fields(params[:fields])
event = surface.action_event(component_id:, action_name:)
```

`action_event` builds the event from what the agent declared, never from what
the browser sent.

A button whose action is `openUrl` renders as a link that opens in a new tab.
URLs follow the specification's security policy. `openUrl` takes an absolute
`http`, `https`, `mailto` or `tel` URL. An image, video or audio source may be
an `http` or `https` URL, a relative one, or a `data:` URL of its own kind
other than SVG. Anything else is blocked, and a media component is drawn
without its source.

`process` takes one message or a list. When a list fails partway, the surfaces
it created are forgotten, so the agent can send the whole payload again. An
update that reached an existing surface before the failure stays applied.

### Function calls (v1.0)

The agent can ask the renderer to run a catalog function with
`callRendererFunction`. `MessageProcessor` runs it only if the catalog marks the
function `agentOnly` or `rendererOrAgent` (the Basic Catalog marks none). It
answers every call, refusals included, and the answers wait until you take them:

```ruby
processor.process(messages)
processor.take_function_responses  # rendererFunctionResponse messages for the agent
```

`take_function_responses` hands each answer over once. Send each one back as the
agent's next turn: `ClientEvent::Parser#parse(response).to_prompt` writes it.
`A2ui.surfaces_in` does not run calls again when it replays history, so process
each new reply as it arrives and take its answers then. The agent's
`agentFunctionResponse` replies are kept in `processor.agent_function_responses`,
keyed by call id.

The demo's catalog (`spec/dummy/app/models/demo_catalog.rb`) adds a
`currentTime` function the agent can call, and `Conversation` sends the answer
back to the agent.

## Your own components

The Basic Catalog lives in `A2ui::Renderer::Html::Components::Default`.
Subclass what you want to change, then install the set once:

```ruby
A2ui::Renderer::Html.default_components =
  A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Button" => BrandedButton)
```

or pass `components:` to a single `Html.new`.

The markup may not need changing at all. Every component carries an
`a2ui-<name>` class, and the demo gets its whole look from one stylesheet over
the default components: `spec/dummy/public/demo.css`.

## Demo

```sh
bundle install
echo "OPENROUTER_API_KEY=..." > .env   # optional; without it the agent replays an example
bin/dummy
```

`/` is a chat with a [RubyLLM](https://rubyllm.com) agent that answers in surfaces
and calls tools when you submit one. Each surface shows what the agent wrote
beside the messages it compiled to. `/gallery` draws the demo's component set
and every example the specification ships. `A2UI_MODEL` picks another model (OpenRouter ids,
`deepseek/deepseek-v4.1-flash` by default). `A2UI_INFERENCE=json` has the model write
JSON instead of Express, and `A2UI_VERSION=0.9.1` runs the demo on the earlier
protocol version. The chat can also switch between Express and JSON as it runs,
and shows the tokens and cost the provider billed for each.

## Development

```sh
bundle exec rspec
bundle exec rubocop
```
