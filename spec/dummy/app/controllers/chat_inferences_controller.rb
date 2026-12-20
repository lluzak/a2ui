# Which inference format the agent answers in: Express or JSON.
class ChatInferencesController < ApplicationController
  def update
    inference = params.require(:inference)
    conversation.switch(inference) if DemoCatalog::INFERENCES.include?(inference)

    redirect_to chat_path
  end
end
