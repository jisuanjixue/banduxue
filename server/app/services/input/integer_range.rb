module Input
  # Shared strict base-10 integer parser with inclusive min/max bounds,
  # raising canonical DomainError on malformed or out-of-range input.
  module IntegerRange
    module_function

    def parse!(raw_value, min:, max:, code:, message:, allow_blank: false, default: nil)
      if raw_value.blank?
        return default if allow_blank

        raise ::DomainError.new(code: code, message: message)
      end

      value = raw_value.is_a?(Integer) ? raw_value : Integer(raw_value.to_s.strip, 10)
      unless value.between?(min, max)
        raise ::DomainError.new(code: code, message: message)
      end

      value
    rescue ArgumentError, TypeError
      raise ::DomainError.new(code: code, message: message)
    end
  end
end
