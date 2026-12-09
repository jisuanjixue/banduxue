ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
require "net/http"

# Hard network isolation guard for the test environment:
# ensures zero third-party HTTP calls escape during tests and every WeChat/AI call
# flows through its injected deterministic adapter seam.
module TestNetworkBlocker
  class ExternalNetworkBlockedError < StandardError; end

  ALLOWED_HOSTS = [ "127.0.0.1", "localhost", "::1" ].freeze

  def connect
    unless ALLOWED_HOSTS.include?(address.to_s)
      raise ExternalNetworkBlockedError,
        "External network request blocked in test environment: #{address}:#{port}"
    end

    super
  end
end

Net::HTTP.prepend(TestNetworkBlocker) unless Net::HTTP.ancestors.include?(TestNetworkBlocker)

module ActiveSupport
  class TestCase
    # Run in a single worker to keep PostgreSQL test DBs clean and deterministic.
    parallelize(workers: 1)

    setup do
      WechatGateway.reset_adapter! if defined?(WechatGateway)
    end
  end
end

module ActionDispatch
  class IntegrationTest
    # Helper to build Bearer authentication headers for request seam tests.
    def auth_headers(token)
      { "Authorization" => "Bearer #{token}" }
    end

    # Helper to parse JSON response body consistently across request tests.
    def json_body
      JSON.parse(response.body)
    end
  end
end
