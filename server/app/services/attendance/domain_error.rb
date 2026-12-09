module Attendance
  # Shared domain error raised across attendance queries, leave management,
  # and check-in/out workflows so controllers rescue one canonical error type.
  class DomainError < StandardError
    attr_reader :code, :http_status

    def initialize(code:, message:, http_status: :unprocessable_entity)
      @code = code
      @http_status = http_status
      super(message)
    end
  end

  # Shared strict YYYY-MM-DD date parser for attendance and leave endpoints.
  module DateParser
    module_function

    def parse!(raw_date, default: Date.current)
      return default if raw_date.blank?

      Date.iso8601(raw_date.to_s.strip)
    rescue ArgumentError
      raise Attendance::DomainError.new(
        code: "invalid_attendance_date",
        message: "日期格式无效，请使用 YYYY-MM-DD 格式"
      )
    end
  end
end
