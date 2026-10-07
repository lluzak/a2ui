# The live demo: talk to an agent that answers with A2UI surfaces.
class ChatsController < ApplicationController
  def show
  end

  def destroy
    Conversation.reset(conversation_id)

    redirect_to chat_path
  end
end
