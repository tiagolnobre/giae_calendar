Rails.application.routes.draw do
  get "up" => "rails/health#show", :as => :rails_health_check

  get "/sign_in", to: "sessions#new", as: :sign_in
  post "/sign_in", to: "sessions#create"
  delete "/sign_out", to: "sessions#destroy", as: :sign_out

  get "/sign_up", to: "registrations#new", as: :sign_up
  post "/sign_up", to: "registrations#create"

  get "/account", to: "registrations#edit", as: :edit_account
  patch "/account", to: "registrations#update"
  put "/account", to: "registrations#update"

  get "/notifications", to: "notifications#index", as: :notifications
  patch "/notifications/:id/read", to: "notifications#mark_read", as: :mark_notification_read

  get "/push_subscriptions/public_key", to: "push_subscriptions#public_key", as: :push_subscription_public_key
  post "/push_subscriptions", to: "push_subscriptions#create"
  delete "/push_subscriptions", to: "push_subscriptions#destroy"

  root to: "sessions#new"

  get "/calendar", to: "calendars#show", as: :calendar
  get "/calendar/history", to: "calendars#history", as: :calendar_history
  post "/calendar/refresh", to: "calendars#refresh", as: :refresh_calendar
  get "/calendar/day_details", to: "calendars#day_details", as: :day_details

  get "/children", to: "children#index", as: :children
  get "/children/new", to: "children#new", as: :new_child
  post "/children", to: "children#create"
  get "/children/:id/edit", to: "children#edit", as: :edit_child
  patch "/children/:id", to: "children#update"
  put "/children/:id", to: "children#update"
  delete "/children/:id", to: "children#destroy", as: :child
  post "/children/:id/select", to: "children#select", as: :select_child

  get "/avaliacoes", to: "avaliacoes#index", as: :avaliacoes
  post "/avaliacoes/refresh", to: "avaliacoes#refresh", as: :refresh_avaliacoes

  namespace :api do
    post "/token", to: "tokens#create", as: :token
    delete "/token", to: "tokens#destroy"

    get "/meals/week", to: "meals#week", as: :meals_week
    get "/children/week_status", to: "children#week_status", as: :children_week_status
  end
end
