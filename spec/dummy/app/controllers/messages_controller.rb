# What the user types.
class MessagesController < ApplicationController
  def create
    conversation.ask(params.require(:text))

    respond_to do |format|
      format.turbo_stream { render turbo_stream: turbo_stream.replace("conversation", partial: "chats/conversation",
        locals: { conversation: conversation }) }
      format.html { redirect_to chat_path }
    end
  end
end
