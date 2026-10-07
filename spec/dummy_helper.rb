# frozen_string_literal: true

# Boots the demo app for the specs that exercise it.
ENV["RAILS_ENV"] ||= "test"

require_relative "dummy/config/environment"
require "rack/test"
