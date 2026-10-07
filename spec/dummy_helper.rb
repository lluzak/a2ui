# frozen_string_literal: true

# Boots the demo app for the specs that exercise it.
ENV["RAILS_ENV"] ||= "test"

require_relative "dummy/config/environment"

# Booting installs the app's components as every renderer's default. The gem's
# own specs share this process and expect the gem's, so the app's specs
# install them again around each example instead.
A2ui::Renderer::Html.default_components = nil
require "rack/test"
