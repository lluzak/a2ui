# Draws the examples bundled with the A2UI specification.
class SurfacesController < ApplicationController
  EXAMPLES = Dir.glob(
    File.join(A2ui::Specification::ROOT, "v0_9_1", "catalogs", "basic", "examples", "*.json")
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
