# frozen_string_literal: true

require_relative "dummy_helper"

RSpec.describe "the dummy app" do
  include Rack::Test::Methods

  def app
    Rails.application
  end

  around do |example|
    Rails.application.reloader.prepare!
    example.run
  ensure
    A2ui::Renderer::Html.default_components = nil
  end

  it "renders a bundled example as a surface" do
    get "/gallery?example=scaffold-simple-login-form"

    expect(last_response.status).to eq(200)
    expect(last_response.body).to include(
      'data-a2ui-surface="gallery-simple-login-form"',
      'name="fields[/username]"'
    )
  end

  it "draws with the daisyUI components the app installed" do
    get "/gallery?example=scaffold-simple-login-form"

    expect(last_response.body).to include('class="input w-full"', "btn btn-")
  end

  it "renders every bundled example" do
    SurfacesController::EXAMPLES.each_key do |name|
      get "/gallery?example=#{name}"

      expect(last_response.status).to eq(200), "#{name} answered #{last_response.status}"
    end
  end
end
