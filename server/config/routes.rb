Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    namespace :v1 do
      get "health", to: "health#show"
      get "wechat/service_events", to: "wechat/service_events#verify"
      post "wechat/service_events", to: "wechat/service_events#receive"

      post "auth/wechat_phone_login", to: "auth#wechat_phone_login"
      post "auth/pilot_openid_login", to: "auth#pilot_openid_login"

      resource :session, only: [ :show, :destroy ] do
        patch :active_role, action: :update_active_role
        patch :profile, action: :update_profile
      end

      get "manager/workspace", to: "workspaces#manager"
      get "tutor/workspace", to: "workspaces#tutor"
      get "parent/workspace", to: "workspaces#parent"
      get "guest/workspace", to: "workspaces#guest"

      namespace :guest do
        get "landing", to: "diagnoses#landing"
        resources :diagnoses, only: [ :index, :show, :create ]
        resources :trial_passes, only: [ :index, :create ]
      end

      namespace :manager do
        resource :supervision_dashboard, only: [ :show ]
        resources :guest_leads, only: [ :index ]
        resources :trial_passes, only: [ :index ] do
          collection do
            post :redeem_by_code
          end
          member do
            post :redeem
            post :convert
          end
        end
        resources :campuses, only: [ :index, :create, :update ] do
          resources :school_classes, only: [ :index, :create ]
          resources :care_groups, only: [ :index, :create ]
          resources :habit_point_rules, only: [ :index, :create, :update, :destroy ]
          resources :honor_badges, only: [ :index, :create, :update, :destroy ]
        end
        resources :school_classes, only: [ :update ]
        resources :care_groups, only: [ :update ]
        resources :tutor_assignments, only: [ :index, :create, :update ]
        resources :students, only: [ :index, :create, :update ] do
          member do
            post :renew
            post :archive
            post :transfer
          end
        end
      end

      namespace :tutor do
        resource :organization, only: [ :show ]
        resources :students, only: [ :index ] do
          resource :homework, only: [ :show ], controller: "student_homeworks" do
            post :custom_tasks, action: :create_custom_task
            delete "custom_tasks/:id", action: :destroy_custom_task
            patch :progress, action: :update_progress
            post "timer/start", action: :start_timer
            post "timer/stop", action: :stop_timer
          end
        end
        resources :attendances, only: [ :index ] do
          collection do
            post :check_in
            post :check_out
          end
        end
        resources :school_homework_lists, only: [ :index ] do
          collection do
            put "", action: :upsert
            post :parse_photo
            post :items, action: :add_item
            delete "items/:id", action: :destroy_item
          end
        end
      end

      namespace :staff do
        get "review_queue", to: "review_queue#index"
        post "students/:student_id/parent_invitations", to: "parent_invitations#create"
        post "daily_reports/:id/acknowledge_next_day_note", to: "daily_reports#acknowledge_next_day_note"
        scope "students/:student_id" do
          resource :daily_report, only: [ :show, :update ], controller: "daily_reports" do
            post :photos, action: :add_photo
            patch "photos/:photo_id", action: :update_photo
            delete "photos/:photo_id", action: :remove_photo
            post :voice, action: :attach_voice
            post :generate
            post :apply_template
            post :confirm_send
          end
          resources :mistake_extractions, only: [ :create ], controller: "mistake_extractions" do
            member do
              post :retry
            end
          end
          resources :mistakes, only: [ :index, :create, :update ], controller: "mistakes" do
            member do
              patch :status, action: :update_status
              post :review
            end
            resource :guide_card, only: [ :show, :create, :update ], controller: "mistake_guide_cards" do
              post :retry
            end
          end
          resources :practice_sheets, only: [ :index, :show, :create ], controller: "practice_sheets" do
            member do
              post :retry
              post :batch_master
              post :settle_reviews
              post :confirm_publish
            end
          end
          resource :habit_points, only: [ :show ], controller: "habit_points" do
            post :redeem
          end
          resources :growth_reports, only: [ :index, :show, :create, :update ], controller: "growth_reports" do
            member do
              post :retry
              post :apply_template
              post :confirm_send
            end
          end
          resource :tutoring_profile, only: [ :show ], controller: "tutoring_profiles" do
            patch :manual_notes
            post :feedbacks, action: :create_feedback
          end
          get :learning_memory_audit, to: "tutoring_profiles#audit"
        end
      end

      get "parent_invitations/:token", to: "parent_invitations#show"
      post "parent_invitations/:token/accept", to: "parent_invitations#accept"

      namespace :parent do
        resources :students, only: [ :index, :show ] do
          resources :family_members, only: [ :index, :destroy ]
          post :family_invitations, to: "family_members#create_invitation"
          resource :daily_overview, only: [ :show ], controller: "daily_overviews"
          resource :attendance, only: [ :show ], controller: "attendances"
          resources :leave_requests, only: [ :create, :destroy ]
          resources :daily_reports, only: [ :index, :show ] do
            member do
              post :reaction
              put :next_day_note
            end
          end
          resources :mistakes, only: [ :index, :show ], controller: "mistakes" do
            member do
              get :guide_card
            end
          end
          resource :habit_points, only: [ :show ], controller: "habit_points"
          resources :growth_reports, only: [ :index, :show ], controller: "growth_reports"
          resources :referrals, only: [ :index ], controller: "referrals"
          resource :progress_poster, only: [ :show ], controller: "progress_posters"
        end
      end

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
