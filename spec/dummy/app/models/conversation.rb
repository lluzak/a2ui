# One live chat, held in memory.
#
# ponytail: a process-local hash, so the demo needs no database of its own; a
# real host would keep the turns in its session store and rebuild surfaces with
# A2ui.surfaces_in.
class Conversation
  STORE = {}
  Turn = Struct.new(:role, :text, :at, :surface_ids)

  # What the agent has cost while answering in one inference format.
  Tally = Struct.new(:calls, :input, :output, :cost) do
    def add(usage)
      self.calls += 1
      self.input += usage.input
      self.output += usage.output
      self.cost += usage.cost.to_f
    end
  end

  attr_reader :turns, :agent, :id, :inference, :spend
  attr_accessor :thinking

  def self.[](id)
    STORE[id] ||= new(id)
  end

  def self.reset(id)
    STORE.delete(id)
  end

  def initialize(id = SecureRandom.uuid, inference: DemoCatalog::INFERENCE, format: DemoCatalog::FORMATS[inference])
    @id = id
    @inference = inference
    @format = format
    @spend = Hash.new { |spend, name| spend[name] = Tally.new(0, 0, 0, 0.0) }
    @written_in = {}
    @turns = []
    @thinking = false
    @agent = Agent.new(format: format)
    @processor = A2ui::Renderer::MessageProcessor.new(catalogs: format.catalogs, functions: DemoCatalog::FUNCTIONS)
    @payloads = Hash.new { |hash, id| hash[id] = [] }
    @sources = Hash.new { |hash, id| hash[id] = [] }
    @owed = []
  end

  def thinking? = thinking

  # Has the agent answer in another inference format from here on. The model
  # is taught a format in its instruction, so this is a new chat with it: the
  # turns stay on the page, and the agent starts without them.
  #
  # @param inference [String] one of DemoCatalog::INFERENCES
  def switch(inference)
    return if inference == @inference

    @inference = inference
    @format = DemoCatalog::FORMATS[inference]
    @agent = Agent.new(format: @format)
    turns << Turn.new("event", "The agent now writes #{inference}. It starts a new chat, without the turns above.",
      Time.current, [])
  end

  # @param usage [Agent::Usage] one call to the model
  def spent(usage)
    spend[inference].add(usage)
  end

  # Takes the question now and answers it off the request.
  #
  # @param text [String] what the user said, or what they did on a surface
  # @param role [String] "user" for what they typed, "event" for what a
  #   surface or the renderer reports
  def ask(text, role: "user")
    turns << Turn.new(role, text, Time.current, [])
    self.thinking = true

    ReplyJob.perform_later(id, text)
  end

  # Runs the agent. Called from the job; the subscriber draws what comes back.
  # What a reply left owed goes out after the run: a message can arrive with
  # tool calls still to make, and a chat takes one question at a time.
  def answer(text)
    @agent.run(text, subscriber: ChatSubscriber.new(id))
    @owed.slice!(0..).each(&:call)
  rescue RubyLLM::Error, RubyLLM::ModelNotFoundError => e
    note(e.message)
    self.thinking = false
  end

  # Takes an agent message apart: the prose goes in the transcript, and any
  # A2UI payload it carries is replayed into the surfaces.
  #
  # @param event [#message_text]
  def absorb(event)
    text = event.message_text
    turn = Turn.new("agent", A2ui.prose_in(text, format: @format), Time.current, [])
    turns << turn
    # Not payload_in, which returns nil for a payload that fails to compile:
    # a rejected payload is exactly what we want to hear about. The processor
    # validates what this lets through.
    parser = @format.parser
    @drawing = nil
    return unless parser.a2ui?(text)

    payload = parser.parse(text, validate: false).filter_map(&:messages).flatten(1)
    return if payload.empty?

    @drawing = payload
    @processor.process(payload)
    payload.each { |message| @payloads[surface_id_of(message)] << message }

    # A surface follows the turn that last changed it. An agent that answers
    # "here are your options" by updating the surface it drew three turns ago
    # would otherwise put the options above the sentence announcing them.
    touched = payload.filter_map { |message| surface_id_of(message) }.uniq
    written = parser.unwrap(text).select(&:a2ui?).map(&:raw)
    touched.each do |sid|
      @sources[sid].concat(written)
      @written_in[sid] = inference
    end
    turns.each { |other| other.surface_ids -= touched }
    turn.surface_ids = touched.select { |sid| surface(sid) }
    answer_function_calls
  rescue A2ui::CompilationError, A2ui::ValidationError => e
    retry_once(e)
  rescue A2ui::Error => e
    note(e.message)
  end

  # @return [Array<A2ui::Renderer::Surface>] every surface the agent has drawn
  def surfaces
    @processor.surface_list
  end

  def surface(id)
    @processor.surface(id)
  end

  # Every message the agent sent for one surface, in order, exactly as it
  # arrived. What the demo draws is downstream of this.
  #
  # @param id [String] surface id
  # @return [Array<Hash>]
  def payload_for(id)
    @payloads[id]
  end

  # The blocks the agent wrote for one surface, before they were compiled:
  # Express, unless the demo runs on JSON.
  #
  # @param id [String] surface id
  # @return [Array<String>]
  def source_for(id)
    @sources[id]
  end

  # @param id [String] surface id
  # @return [String, nil] the inference format the surface was last written in
  def written_in(id)
    @written_in[id]
  end

  # @param name [String] the tool the agent reached for
  # @param arguments [Hash, String] what it passed
  def note_tool(name, arguments)
    turns << Turn.new("tool", "#{name}(#{JSON.generate(arguments)})", Time.current, [])
  end

  # @param text [String] something that went wrong, shown in the transcript
  def note(text)
    turns << Turn.new("error", text, Time.current, [])
  end

  private

  def surface_id_of(message)
    body = message.values.grep(Hash).first
    body.is_a?(Hash) ? body["surfaceId"] : nil
  end

  # The agent asked the renderer to run a function. The answer goes back as
  # the next turn, the same way an action on a surface does.
  def answer_function_calls
    @processor.take_function_responses.each do |response|
      prompt = A2ui::ClientEvent::Parser.new(catalog: @format.default_catalog).parse(response).to_prompt
      @owed << -> { ask(prompt, role: "event") }
    end
  end

  # Hands the model its own rejection so it can correct the payload, as the
  # protocol's own error message rather than prose: an agent told which field
  # was wrong fixes that field, where one told "validation failed" tends to
  # rewrite the whole surface.
  def retry_once(error)
    event = A2ui::ClientEvent.validation_failed(
      error, surface_id: surface_id_of(Array(@drawing).first || {}).to_s
    )
    told = A2ui::ClientEvent::Error.new(event).to_prompt

    note("#{told} Asking the agent to fix it.")
    @owed << -> { ReplyJob.perform_later(id, "#{told} Send the whole payload again, corrected.") }
  end
end
