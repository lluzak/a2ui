Rails.application.routes.draw do
  root "chats#show"

  resource :chat, only: [ :show, :destroy ] do
    resources :messages, only: :create
    resources :actions, only: :create
    resource :inference, only: :update, controller: "chat_inferences"
  end

  resource :surface, only: :show, path: "gallery"
end
