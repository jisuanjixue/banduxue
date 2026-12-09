module Access
  # Canonical authorization-denied exception raised by Access::Scope#authorize_*!
  # Rescued centrally in Api::V1::BaseController to emit consistent 403 JSON envelopes.
  class DeniedError < StandardError
    attr_reader :code, :http_status

    def initialize(code:, message:, http_status: :forbidden)
      @code = code
      @http_status = http_status
      super(message)
    end
  end
end
