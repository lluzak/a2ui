require_relative "boot"

require "rails"
require "action_controller/railtie"
require "action_view/railtie"

require "a2ui"

module Dummy
  # A host for the A2UI renderer: no database, no assets.
  class Application < Rails::Application
    config.load_defaults 8.0
    config.root = File.expand_path("..", __dir__)
    config.eager_load = false
    config.consider_all_requests_local = true
    config.secret_key_base = "dummy"
    config.hosts.clear

    # Every surface in the app draws with daisyUI, without each view asking.
    # to_prepare runs again on reload, so an edited component is picked up.
    config.to_prepare { A2ui::Renderer::Html.default_components = DaisyUi::COMPONENTS }
  end
end
