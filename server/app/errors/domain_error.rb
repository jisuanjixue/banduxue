# Canonical base domain exception carrying a stable machine-readable error code,
# user-facing Chinese message, HTTP status, and optional structured details.
# Rescued once at the HTTP seam in Api::V1::BaseController.
class DomainError < StandardError
  attr_reader :code, :http_status, :details

  def initialize(code:, message:, http_status: :unprocessable_entity, details: nil)
    @code = code
    @http_status = http_status
    @details = details
    super(message)
  end
end
