# Runs the agent off the request, so the page can show the question straight
# away and fill in the answer when it arrives.
class ReplyJob < ApplicationJob
  def perform(conversation_id, text)
    Conversation[conversation_id].answer(text)
  end
end
