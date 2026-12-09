module Access
  # Authorization-denied domain error raised by Access::Scope#authorize_*!
  # Inherits from canonical DomainError so Api::V1::BaseController handles all 403s uniformly.
  class DeniedError < ::DomainError
    def initialize(code:, message:, http_status: :forbidden)
      super(code: code, message: message, http_status: http_status)
    end
  end
end
