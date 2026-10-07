# frozen_string_literal: true

require_relative "dummy_helper"

RSpec.describe "the dummy app" do
  include Rack::Test::Methods

  def app
    Rails.application
  end

  it "renders a bundled example as a surface" do
    get "/gallery?example=00_simple-login-form"

    expect(last_response.status).to eq(200)
    expect(last_response.body).to include(
      'data-a2ui-surface="gallery-simple-login-form"',
      'name="fields[/username]"'
    )
  end

  it "renders every bundled example" do
    SurfacesController::EXAMPLES.each_key do |name|
      get "/gallery?example=#{name}"

      expect(last_response.status).to eq(200), "#{name} answered #{last_response.status}"
    end
  end
end
