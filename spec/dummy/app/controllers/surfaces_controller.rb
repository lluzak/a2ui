# Draws the demo's own component set and the examples bundled with the A2UI
# specification.
class SurfacesController < ApplicationController
  EXAMPLES = Dir.glob(
    DemoCatalog::FORMAT.default_catalog.specification.examples_glob
  ).sort.to_h { |path| [ File.basename(path, ".json"), path ] }.freeze

  # Every input the Basic Catalog has, in Express so one source draws on
  # either protocol version.
  COMPONENT_SET = <<~EXPRESS
    <a2ui>
    surface("component-set")
    $/booking/name = "Inês Almeida"
    $/booking/notes = "Window table if there is one."
    $/booking/when = "2026-12-26T20:00"
    $/booking/seating = ["inside"]
    $/booking/remind = true
    $/booking/party = 4
    body = Text("Body text, for what the agent has to say alongside the controls.")
    caption = Text("Caption, for the note under a field or a picture.", "caption")
    primaryText = Text("Primary")
    primary = Button(primaryText, "primary", Event("primary"))
    plainText = Text("Default")
    plain = Button(plainText, "default", Event("default"))
    borderlessText = Text("Borderless")
    borderless = Button(borderlessText, "borderless", Event("borderless"))
    buttons = Row([primary, plain, borderless])
    name = TextField("Name on the booking", $/booking/name)
    notes = TextField("Anything we should know?", $/booking/notes, variant="longText")
    when = DateTimeInput($/booking/when, true, true, label="Date and time")
    seating = ChoicePicker("Seating", "mutuallyExclusive", [{label: "Inside", value: "inside"}, {label: "Terrace", value: "terrace"}], $/booking/seating)
    remind = CheckBox("Send me a reminder the day before", $/booking/remind)
    party = Slider("Party size", 1, 12, $/booking/party)
    cardTitle = Text("Prado")
    cardNote = Text("Seasonal farm-to-table in Baixa. Table for two, 20:00.", "caption")
    cardBody = Column([cardTitle, cardNote])
    card = Card(cardBody)
    rule1 = Divider()
    rule2 = Divider()
    rule3 = Divider()
    root = Column([body, caption, rule1, buttons, rule2, name, notes, when, seating, remind, party, rule3, card])
    </a2ui>
  EXPRESS

  helper_method :surface, :example_name

  def show
  end

  private

  # @return [String, nil] nil for the component set
  def example_name
    params[:example] if EXAMPLES.key?(params[:example])
  end

  def surface
    @surface ||= begin
      processor = A2ui::Renderer::MessageProcessor.new(catalogs: DemoCatalog::FORMAT.catalogs)
      processor.process(messages)
      processor.surface_list.first
    end
  end

  def messages
    return JSON.parse(File.read(EXAMPLES.fetch(example_name)))["messages"] if example_name

    DemoCatalog.format(inference: "express").parser.parse(COMPONENT_SET).filter_map(&:messages).flatten(1)
  end
end
