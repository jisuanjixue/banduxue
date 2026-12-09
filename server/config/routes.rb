Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      get "health", to: "health#show"

      post "auth/wechat_phone_login", to: "auth#wechat_phone_login"

      resource :session, only: [ :show, :destroy ] do
        patch :active_role, action: :update_active_role
        patch :profile, action: :update_profile
      end

      get "manager/workspace", to: "workspaces#manager"
      get "tutor/workspace", to: "workspaces#tutor"
      get "parent/workspace", to: "workspaces#parent"
      get "guest/workspace", to: "workspaces#guest"

      resources :media_assets, only: [ :create ] do
        member do
          get :signed_url
        end
      end
    end
  end

  # Defines the root path route ("/")
  # root "posts#index"
end
