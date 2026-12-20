# frozen_string_literal: true

require_relative "dummy_helper"
require "active_support/testing/time_helpers"

RSpec.describe "the live chat demo" do
  include Rack::Test::Methods
  include ActiveSupport::Testing::TimeHelpers

  def app
    Rails.application
  end

  before do
    ActionController::Base.allow_forgery_protection = false
    header "Accept", "text/html"
    # Never call a real model from the suite, whatever is in .env.
    allow(Agent).to receive(:configured?).and_return(false)
    Conversation::STORE.clear
  end

  def surface_form
    last_response.body[/<input[^>]*name="surface"[^>]*>/].to_s
  end

  it "draws the surface the agent answered with" do
    post "/chat/messages", "text" => "I want a trip to Lisbon"
    follow_redirect!

    expect(last_response.body).to include("I want a trip to Lisbon", "Here is what I found.")
    expect(last_response.body).to include('data-a2ui-surface="gallery-interactive-button"',
      'name="trigger[action_button]" value="button_clicked"')
  end

  it "shows what the agent wrote beside the messages it compiled to" do
    post "/chat/messages", "text" => "hello"
    follow_redirect!

    expect(last_response.body).to include("Written by the agent · express", 'surface(&quot;gallery-interactive-button&quot;)')
  end

  it "switches the agent to JSON and back, keeping what each format cost" do
    get "/chat"
    conversation = Conversation[last_request.session[:conversation_id]]
    conversation.spent(Agent::Usage.new(1200, 340, 0.0021))

    patch "/chat/inference", "inference" => "json"
    post "/chat/messages", "text" => "hello"
    follow_redirect!

    expect(conversation.inference).to eq("json")
    expect(last_response.body).to include("Written by the agent · json", "340 tokens out · 1,200 in", "1 call · $0.0021")
  end

  it "ignores an inference format the demo does not have" do
    patch "/chat/inference", "inference" => "yaml"

    expect(Conversation[last_request.session[:conversation_id]].inference).to eq("express")
  end

  it "feeds an action on that surface back as the next turn" do
    post "/chat/messages", "text" => "hello"
    follow_redirect!
    surface_id = surface_form[/value="([^"]+)"/, 1]

    post "/chat/actions", { "surface" => surface_id, "trigger" => { "action_button" => "button_clicked" } }
    follow_redirect!

    expect(last_response.body).to include(
      "The user triggered &quot;button_clicked&quot; on component &quot;action_button&quot;"
    )
  end

  it "stands the model down when the provider rejects the key" do
    allow(Agent).to receive(:configured?).and_return(true)
    allow_any_instance_of(RubyLLM::Chat).to receive(:ask).and_raise(RubyLLM::UnauthorizedError.new(nil, "User not found."))

    post "/chat/messages", "text" => "hello"
    follow_redirect!

    expect(last_response.body).to include("User not found.", "replaying an example")
    expect(last_response.body).to include('data-a2ui-surface="gallery-interactive-button"')
  end

  it "hands a rejected payload back to the agent to fix" do
    replies = [ rejected_payload, good_payload ]
    allow_any_instance_of(Agent).to receive(:run) do |_agent, _text, subscriber:|
      subscriber.agent_message(Agent::Reply.new(replies.shift))
    end

    post "/chat/messages", "text" => "hello"
    follow_redirect!

    expect(last_response.body).to include("Asking the agent to fix it")
    expect(last_response.body).to include('data-a2ui-surface="gallery-interactive-button"')
  end

  it "sends what the user picked with the button that submits it" do
    catalog = A2ui.default_format.default_catalog
    replies = [ wrap([
      { "version" => "1.0", "createSurface" => { "surfaceId" => "booking", "catalogId" => catalog.catalog_id } },
      { "version" => "1.0", "updateDataModel" => { "surfaceId" => "booking", "path" => "/time", "value" => "18:00" } },
      { "version" => "1.0", "updateComponents" => { "surfaceId" => "booking", "components" => [
        { "id" => "root", "component" => "Column", "children" => %w[time book] },
        { "id" => "time", "component" => "ChoicePicker", "value" => { "@path" => "/time" },
          "options" => [ { "label" => "18:00", "value" => "18:00" }, { "label" => "19:00", "value" => "19:00" } ] },
        { "id" => "book", "component" => "Button", "child" => "book_label",
          "action" => { "event" => { "name" => "book", "context" => { "time" => { "@path" => "/time" } } } } },
        { "id" => "book_label", "component" => "Text", "text" => "Book" }
      ] } }
    ]) ]
    heard = []
    allow_any_instance_of(Agent).to receive(:run) do |_agent, text, subscriber:|
      heard << text
      subscriber.agent_message(Agent::Reply.new(replies.shift || "Booked."))
    end

    post "/chat/messages", "text" => "book me a table"
    follow_redirect!
    expect(last_response.body).to include('name="fields[/time]" value="18:00" checked')

    post "/chat/actions", { "surface" => "booking", "fields" => { "/time" => "19:00" }, "trigger" => { "book" => "book" } }

    expect(heard.last).to eq(
      'The user triggered "book" on component "book" of surface "booking" with {"time":"19:00"}.'
    )
  end

  it "runs a function the agent calls on the renderer and hands it the answer" do
    replies = [ wrap([ { "version" => "1.0", "callRendererFunction" => { "functionCallId" => "now",
      "callFunction" => { "@call" => "currentTime", "catalogId" => DemoCatalog::FORMAT.default_catalog.catalog_id,
                          "args" => {} } } } ]), good_payload ]
    heard = []
    allow_any_instance_of(Agent).to receive(:run) do |_agent, text, subscriber:|
      heard << text
      subscriber.agent_message(Agent::Reply.new(replies.shift))
    end

    travel_to(Time.utc(2026, 8, 28, 19)) { post "/chat/messages", "text" => "book me a table" }

    expect(heard.last).to eq('The renderer answered function call "now" with "2026-08-28T19:00:00Z".')
  end

  # A date the model wrote as 2026-08-28T19:00, which is ISO-ish but matches
  # none of the formats the catalog allows.
  def rejected_payload
    catalog = A2ui.default_format.default_catalog
    wrap([
      { "version" => "1.0", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } },
      { "version" => "1.0", "updateComponents" => { "surfaceId" => "s1", "components" => [
        { "id" => "root", "component" => "DateTimeInput", "enableDate" => true,
          "value" => { "@path" => "/when" }, "min" => "2026-08-28T19:00" }
      ] } }
    ])
  end

  def good_payload
    path = File.join(A2ui::Specification::ROOT, "v1_0/catalogs/basic/examples/scaffold-interactive-button.json")
    wrap(JSON.parse(File.read(path)).fetch("messages"))
  end

  def wrap(messages)
    "Here you go. #{DemoCatalog::FORMAT.parser.decompile(messages)}"
  end

  it "disables a surface while the agent is working" do
    post "/chat/messages", "text" => "hello"
    follow_redirect!
    expect(last_response.body).not_to include("<fieldset disabled")

    Conversation[last_request.session[:conversation_id]].thinking = true
    get "/chat"

    expect(last_response.body).to include("<fieldset disabled")
  end

  it "refuses an action the component never declared" do
    post "/chat/messages", "text" => "hello"
    follow_redirect!
    surface_id = surface_form[/value="([^"]+)"/, 1]

    post "/chat/actions", { "surface" => surface_id, "trigger" => { "action_button" => "wire_me_money" } }
    follow_redirect!

    expect(last_response.body).to include("declares action")
  end

  # A2UI_VERSION and A2UI_INFERENCE start the demo in any of these.
  [ [ "1.0", :json ], [ "0.9.1", :express ], [ "0.9.1", :json ] ].each do |version, inference|
    it "replays its example on v#{version} in #{inference}" do
      conversation = Conversation.new(format: DemoCatalog.format(version: version, inference: inference))
      subscriber = double(run_started: nil, run_finished: nil)
      allow(subscriber).to receive(:agent_message) { |reply| conversation.absorb(reply) }

      conversation.agent.run("hello", subscriber: subscriber)

      expect(conversation.turns.map(&:role)).to eq(%w[agent])
      surface = conversation.surface("gallery-interactive-button")
      expect(A2ui::Renderer::Html.new(surface: surface, action_path: "/chat/actions").render)
        .to include('name="trigger[action_button]" value="button_clicked"')
    end
  end
end
