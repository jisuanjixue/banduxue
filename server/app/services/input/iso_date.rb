module Input
  # Shared strict YYYY-MM-DD date parser raising canonical DomainError on malformed input.
  module IsoDate
    module_function

    def parse!(raw_value, default: nil, code: "invalid_date", message: "日期格式无效，请使用 YYYY-MM-DD 格式")
      return default if raw_value.blank?
      return raw_value if raw_value.instance_of?(Date)

      Date.iso8601(raw_value.to_s.strip)
    rescue ArgumentError, Date::Error
      raise ::DomainError.new(code: code, message: message)
    end
  end
end
