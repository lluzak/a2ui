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
