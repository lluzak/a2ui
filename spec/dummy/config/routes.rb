Rails.application.routes.draw do
  root "surfaces#show"

  resource :surface, only: :show, path: "gallery"
end
