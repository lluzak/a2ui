class ApplicationController < ActionController::Base
  protect_from_forgery with: :exception

  private

  helper_method :conversation

  def conversation
    Conversation[conversation_id]
  end

  def conversation_id
    session[:conversation_id] ||= SecureRandom.uuid
  end
end
