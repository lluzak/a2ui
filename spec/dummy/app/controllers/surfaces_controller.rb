# Draws the examples bundled with the A2UI specification.
class SurfacesController < ApplicationController
  EXAMPLES = Dir.glob(
    A2ui::Specification.for(A2ui::Constants::DEFAULT_VERSION).examples_glob
  ).sort.to_h { |path| [ File.basename(path, ".json"), path ] }.freeze

  helper_method :surface, :example_name

  def show
  end

  private

  def example_name
    EXAMPLES.key?(params[:example]) ? params[:example] : EXAMPLES.keys.first
  end

  def surface
    @surface ||= begin
      messages = JSON.parse(File.read(EXAMPLES.fetch(example_name)))["messages"]
      processor = A2ui::Renderer::MessageProcessor.new(catalogs: [ A2ui.default_format.default_catalog ])
      processor.process(messages)
      processor.surface_list.first
    end
  end
end
