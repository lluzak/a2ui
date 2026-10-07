require_relative "boot"

require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "active_job/railtie"
require "action_cable/engine"
require "turbo-rails"
require "ruby_llm"
require "dotenv"

require "a2ui"

# The chat talks to a real model when a key is around, from the same .env a
# host app would read.
Dotenv.load(File.expand_path("../../../.env", __dir__))

module Dummy
  # A host for the A2UI renderer and an agent that answers with it.
  class Application < Rails::Application
    config.load_defaults 8.0
    config.root = File.expand_path("..", __dir__)
    config.eager_load = false
    config.consider_all_requests_local = true
    config.secret_key_base = "dummy"
    config.hosts.clear
    # Inline in tests so a run finishes before the response is rendered; async
    # in the app so the page shows the question while the agent works.
    config.active_job.queue_adapter = Rails.env.test? ? :inline : :async

    # Every surface in the app draws with daisyUI, without each view asking.
    # to_prepare runs again on reload, so an edited component is picked up.
    config.to_prepare { A2ui::Renderer::Html.default_components = DaisyUi::COMPONENTS }

    config.before_initialize do
      RubyLLM.configure do |llm|
        llm.openrouter_api_key = ENV["OPENROUTER_API_KEY"]
        llm.anthropic_api_key = ENV["ANTHROPIC_API_KEY"]
      end
    end
  end
end
