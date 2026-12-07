# frozen_string_literal: true

require_relative "dummy_helper"

RSpec.describe "the live chat demo" do
  include Rack::Test::Methods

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

  # A date the model wrote as 2026-08-28T19:00, which is ISO-ish but matches
  # none of the formats the catalog allows.
  def rejected_payload
    catalog = A2ui.default_format.default_catalog
    wrap([
      { "version" => "v0.9.1", "createSurface" => { "surfaceId" => "s1", "catalogId" => catalog.catalog_id } },
      { "version" => "v0.9.1", "updateComponents" => { "surfaceId" => "s1", "components" => [
        { "id" => "root", "component" => "DateTimeInput", "enableDate" => true,
          "value" => { "path" => "/when" }, "min" => "2026-08-28T19:00" }
      ] } }
    ])
  end

  def good_payload
    path = File.join(A2ui::Specification::ROOT, "v0_9_1/catalogs/basic/examples/scaffold-interactive-button.json")
    wrap(JSON.parse(File.read(path)).fetch("messages"))
  end

  def wrap(messages)
    "Here you go. #{A2ui::Constants::OPEN_TAG}#{JSON.generate(messages)}#{A2ui::Constants::CLOSE_TAG}"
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
end
