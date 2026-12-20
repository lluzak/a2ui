# Turns what the agent does into Turbo Stream updates.
#
# Agent calls these from RubyLLM's callbacks as a run progresses, which is
# where the A2UI payloads are taken out of the replies: the host does not wait
# for the run to finish to draw a surface.
class ChatSubscriber
  def initialize(conversation_id)
    @conversation_id = conversation_id
  end

  def run_started
    conversation.thinking = true
    broadcast
  end

  def tool_call(call)
    conversation.note_tool(call.name, call.arguments)
    broadcast
  end

  def usage(usage)
    conversation.spent(usage)
    broadcast
  end

  def agent_message(event)
    conversation.absorb(event)
    broadcast
  end

  def run_finished
    conversation.thinking = false
    broadcast
  end

  private

  def conversation
    Conversation[@conversation_id]
  end

  def broadcast
    Turbo::StreamsChannel.broadcast_replace_to(
      @conversation_id,
      target: "conversation",
      partial: "chats/conversation",
      locals: { conversation: conversation }
    )
    Turbo::StreamsChannel.broadcast_replace_to(
      @conversation_id,
      target: "spend",
      partial: "chats/spend",
      locals: { conversation: conversation }
    )
  end
end
