# The agent: a RubyLLM chat that answers in A2UI.
#
# The whole integration is the instruction. A2ui writes the system prompt that
# teaches the model the component catalog and the protocol rules; RubyLLM runs
# the conversation and the tool calls.
module Concierge
  # Cheap on purpose: the demo runs a lot of turns, and what it proves is the
  # protocol, not the model. Override with A2UI_MODEL for a stronger one.
  MODEL = ENV.fetch("A2UI_MODEL", "deepseek/deepseek-v4.1-flash")
  PROVIDER = ENV.fetch("A2UI_PROVIDER", "openrouter").to_sym

  TOOLS = [ Tools::FindRestaurants, Tools::BookTable ].freeze

  CLOCK = <<~CLOCK
    You do not know today's date. Before you offer dates, send a
    callRendererFunction message calling currentTime, and wait for the
    renderer's answer. The call is A2UI like any other message: the renderer
    only sees it inside the A2UI tags.
  CLOCK

  ROLE = <<~ROLE
    You are a travel concierge. Answer with a short sentence of prose and,
    whenever the reply would benefit from a form, a list, or a choice, an A2UI
    surface.

    Draw a new surface for each answer, with its own id, so it sits beside the
    reply it belongs to in the conversation. Update a surface you already drew
    only while the user is still filling it in.

    When someone submits a surface you drew, call a tool with what they chose
    rather than inventing an answer: find_restaurants to search, book_table to
    book. Draw the result as a surface too - never leave a promise like "here
    are your options" without the options beside it.

    #{CLOCK if DemoCatalog.calls?}
  ROLE

  # @param format [A2ui::Format] what the agent is taught to answer in
  # @return [String] the system prompt
  def self.instruction(format = DemoCatalog::FORMAT)
    format.prompt(role: ROLE)
  end

  # A fresh chat; it keeps its own history from then on.
  #
  # assume_model_exists: ruby_llm's bundled model registry goes stale, and a
  # model released after the gem would otherwise be refused before any request.
  #
  # @param format [A2ui::Format]
  # @return [RubyLLM::Chat]
  def self.chat(format = DemoCatalog::FORMAT)
    RubyLLM.chat(model: MODEL, provider: PROVIDER, assume_model_exists: true)
      .with_instructions(instruction(format))
      .with_tools(*TOOLS)
  end
end
