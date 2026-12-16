module Privacy
  # Deep in-process privacy module that defensively scrubs minor-identifying PII
  # (legal full name, day-school name, and Chinese/numeric class labels) from free-text
  # excerpts before they are rendered into shareable progress posters or referral cards.
  module MinorTextScrubber
    CHINESE_GRADES = %w[一 二 三 四 五 六].freeze
    DEFAULT_MAX_LENGTH = 72
    SCHOOL_PLACEHOLDER = "校内"
    CAMPUS_PLACEHOLDER = "本校区"
    PHONE_PLACEHOLDER = "[已脱敏号码]"
    MAINLAND_MOBILE_RE = /(?<!\d)1[3-9]\d[\s-]?\d{4}[\s-]?\d{4}(?!\d)/

    module_function

    def scrub(raw_text, student:, max_length: DEFAULT_MAX_LENGTH)
      text = raw_text.to_s.strip
      return "" if text.empty?

      if student&.full_name.present? && student.full_name != student.nickname
        replacement = student.nickname.presence || "同学"
        text = text.gsub(student.full_name, replacement)
      end

      sensitive_school_patterns(student&.school_class).each do |sensitive|
        text = text.gsub(sensitive, SCHOOL_PLACEHOLDER)
      end

      collapsed = text.gsub(/#{SCHOOL_PLACEHOLDER}+/, SCHOOL_PLACEHOLDER)
      max_length.present? ? collapsed.slice(0, max_length.to_i) : collapsed
    end

    # Strict outbound AI prompt scrubber: strips student legal full_name, day-school name &
    # class labels, campus name, campus phone, all bound parent phone numbers, and any
    # 11-digit mainland mobile phone pattern before text crosses the AiGateway seam.
    def scrub_for_ai(raw_text, student:, max_length: nil)
      text = scrub(raw_text, student: student, max_length: nil)
      return "" if text.empty?

      if student&.campus&.name.present?
        text = text.gsub(student.campus.name, CAMPUS_PLACEHOLDER)
      end

      phone_tokens = collect_sensitive_phones(student)
      phone_tokens.each do |phone|
        text = text.gsub(phone, PHONE_PLACEHOLDER)
      end

      text = text.gsub(MAINLAND_MOBILE_RE, PHONE_PLACEHOLDER)
      max_length.present? ? text.slice(0, max_length.to_i) : text
    end

    def collect_sensitive_phones(student)
      return [] if student.nil?

      phones = []
      if student.campus&.contact_phone.present?
        phones << student.campus.contact_phone.to_s.strip
      end

      parent_phones =
        if student.association(:bound_parents).loaded?
          student.bound_parents.filter_map(&:phone_number)
        else
          student.bound_parents.pluck(:phone_number)
        end
      phones.concat(parent_phones)

      expanded = phones.compact.map { |p| p.to_s.strip }.reject(&:empty?).flat_map do |p|
        digits = p.gsub(/\D/, "")
        variants = [ p ]
        if digits.length == 11
          variants << digits
          variants << "#{digits[0, 3]}-#{digits[3, 4]}-#{digits[7, 4]}"
          variants << "#{digits[0, 3]} #{digits[3, 4]} #{digits[7, 4]}"
        end
        variants
      end

      expanded.uniq.sort_by { |s| -s.length }
    end

    def sensitive_school_patterns(school_class)
      return [] if school_class.nil?

      grade = school_class.grade.to_i
      class_num = school_class.class_number.to_i
      valid_grade = grade.between?(1, CHINESE_GRADES.size)
      chinese_grade = valid_grade ? CHINESE_GRADES[grade - 1] : nil
      school_name = school_class.school_name.presence

      patterns = [
        school_class.respond_to?(:full_name) ? school_class.full_name.presence : nil,
        school_class.respond_to?(:display_name) ? school_class.display_name.presence : nil,
        school_name && chinese_grade && class_num.positive? ? "#{school_name}#{chinese_grade}年级#{class_num}班" : nil,
        school_name && valid_grade && class_num.positive? ? "#{school_name}#{grade}年级#{class_num}班" : nil,
        chinese_grade && class_num.positive? ? "#{chinese_grade}年级#{class_num}班" : nil,
        chinese_grade && class_num.positive? ? "#{chinese_grade}(#{class_num})班" : nil,
        chinese_grade && class_num.positive? ? "#{chinese_grade}（#{class_num}）班" : nil,
        valid_grade && class_num.positive? ? "#{grade}年级#{class_num}班" : nil,
        valid_grade && class_num.positive? ? "#{grade}(#{class_num})班" : nil,
        valid_grade && class_num.positive? ? "#{grade}（#{class_num}）班" : nil,
        valid_grade && class_num.positive? ? "#{grade}-#{class_num}班" : nil,
        valid_grade && class_num.positive? ? "#{grade}.#{class_num}班" : nil,
        school_name
      ]

      # Replace longer phrases first so partial overlaps never leave dangling class suffixes.
      patterns.compact.uniq.sort_by { |s| -s.length }
    end
  end
end
