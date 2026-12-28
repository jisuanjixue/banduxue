require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailer/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Server
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Beijing timezone for campus attendance dates and evening-care reports
    config.time_zone = "Beijing"

    # Short-lived private signed URL TTL (15 minutes) for minor media assets
    config.active_storage.service_urls_expire_in = 15.minutes

    # Banduxue domain configuration
    config.x.banduxue.initial_manager_phones = ENV.fetch("INITIAL_MANAGER_PHONES", "")
      .split(",")
      .map(&:strip)
      .reject(&:empty?)
    config.x.banduxue.wechat_adapter = ENV.fetch("WECHAT_ADAPTER", Rails.env.production? ? "live" : "fake").to_sym
    config.x.banduxue.ai_adapter = ENV.fetch("AI_ADAPTER", Rails.env.production? ? "openai_compatible" : "fake").to_sym
    # ADR-0012: Personal-entity pilot OpenID login seam (disabled by default in enterprise mode).
    config.x.banduxue.pilot_openid_auth_enabled = ActiveModel::Type::Boolean.new.cast(
      ENV.fetch("PILOT_OPENID_AUTH_ENABLED", "false")
    )
    config.x.banduxue.pilot_activation_passcode = ENV.fetch("PILOT_ACTIVATION_PASSCODE", "").strip

    # Support X-Http-Method-Override for WeChat wx.request PATCH compatibility
    config.middleware.use Rack::MethodOverride

    # Only loads a smaller set of middleware suitable for API only apps.
    # Middleware like session, flash, cookies can be added back manually.
    # Skip views, helpers and assets when generating a new resource.
    config.api_only = true
  end
end
