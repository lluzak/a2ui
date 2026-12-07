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

`Format#parser` and `Format#stream_parser` say why a payload was rejected, and
`A2ui::ClientEvent.validation_failed` turns that into the protocol error an agent
can correct.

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

## Your own components

The Basic Catalog lives in `A2ui::Renderer::Html::Components::Default`.
Subclass what you want to change, then install the set once:

```ruby
A2ui::Renderer::Html.default_components =
  A2ui::Renderer::Html::Components::Default::COMPONENTS.merge("Button" => BrandedButton)
```

or pass `components:` to a single `Html.new`. `spec/dummy/app/models/daisy_ui.rb`
is a complete example.

## Demo

```sh
bundle install
echo "OPENROUTER_API_KEY=..." > .env   # optional; without it the agent replays an example
bin/dummy
```

`/` is a chat with a [RubyLLM](https://rubyllm.com) agent that answers in surfaces
and calls tools when you submit one; `/gallery` draws every example the
specification ships. `A2UI_MODEL` picks another model (OpenRouter ids,
`google/gemini-2.5-flash` by default).

## Development

```sh
bundle exec rspec
bundle exec rubocop
```
