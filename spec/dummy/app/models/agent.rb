# The other side of the conversation.
#
# Runs the Concierge chat when there is a key to run it with, and replays a
# bundled example when there is not, so the app still works and the specs never
# call out. RubyLLM owns the conversation; A2UI only wrote the instruction and
# reads the payloads back out of the replies.
class Agent
  # A reply the subscriber can take apart: A2ui reads #message_text.
  Reply = Struct.new(:message_text)

  # What one call to the model cost, as the provider billed it.
  Usage = Struct.new(:input, :output, :cost)

  def self.configured?
    ENV["OPENROUTER_API_KEY"].present? || ENV["ANTHROPIC_API_KEY"].present?
  end

  # Why the demo is not talking to a model, if it isn't.
  attr_reader :failure

  def initialize(format: DemoCatalog::FORMAT)
    @format = format
    @failure = "No API key set." unless self.class.configured?
    @chat = listening(Concierge.chat(format)) if live?
  end

  def live?
    @failure.nil?
  end

  # @param text [String] what the user said, or what they did on a surface
  # @param subscriber [ChatSubscriber] told as the run progresses
  def run(text, subscriber:)
    return replay(subscriber) unless live?

    @subscriber = subscriber
    subscriber.run_started
    @chat.ask(text)
    subscriber.run_finished
  rescue RubyLLM::Error, RubyLLM::ModelNotFoundError => e
    # A key the provider rejects is worse than no key at all: every turn would
    # fail. Stand the agent down and carry on with the bundled example.
    @failure = "#{e.class.name.demodulize}: #{e.message}"
    replay(subscriber)
  end

  private

  # Callbacks accumulate on a chat, so they are registered once and report to
  # whichever run is current. A reply that only calls tools carries no text,
  # and there is nothing to draw from it.
  def listening(chat)
    chat.before_tool_call { |call| @subscriber.tool_call(call) }
    chat.after_message do |message|
      next unless message&.role == :assistant

      @subscriber.usage(usage_of(message))
      text = message.content
      @subscriber.agent_message(Reply.new(text)) if text.is_a?(String) && !text.empty?
    end
  end

  # OpenRouter prices each call in its answer; another provider leaves the
  # cost out, and the demo then shows tokens alone.
  def usage_of(message)
    body = message.raw.respond_to?(:body) ? message.raw.body : nil
    cost = body.is_a?(Hash) ? body.dig("usage", "cost") : nil

    Usage.new(message.input_tokens.to_i, message.output_tokens.to_i, cost)
  end

  def replay(subscriber)
    subscriber.run_started
    subscriber.agent_message(Reply.new(canned_reply))
    subscriber.run_finished
  end

  # Replays a bundled example, dropping the surface it creates once that
  # surface exists - a second createSurface for the same id is an error, and a
  # real agent updates the surface it already drew.
  def canned_reply
    example = File.join(File.dirname(@format.default_catalog.specification.examples_glob), "scaffold-interactive-button.json")
    messages = JSON.parse(File.read(example)).fetch("messages")
    messages = messages.reject { |message| message.key?("createSurface") } unless @drawn.nil?
    @drawn = true

    "Here is what I found. #{@format.parser.decompile(messages)}"
  end
end
