module Privacy
  # Deep in-process privacy module that defensively scrubs minor-identifying PII
  # (legal full name, day-school name, and Chinese/numeric class labels) from free-text
  # excerpts before they are rendered into shareable progress posters or referral cards.
  module MinorTextScrubber
    CHINESE_GRADES = %w[一 二 三 四 五 六].freeze
    DEFAULT_MAX_LENGTH = 72
    STUDENT_PLACEHOLDER = "该学员"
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

    # Returns a non-identifying student label safe for outbound AI prompts and contexts.
    # Uses `student.nickname` ONLY when present and strictly distinct from `student.full_name`,
    # otherwise returns "该学员" so legal full_name never leaks even when full_name == nickname.
    def safe_ai_student_label(student)
      return STUDENT_PLACEHOLDER if student.nil?

      nick = student.nickname.to_s.strip
      full = student.full_name.to_s.strip
      return STUDENT_PLACEHOLDER if nick.empty? || nick == full

      cleaned = strip_non_name_ai_pii(nick, student: student)
      cleaned.empty? ? STUDENT_PLACEHOLDER : cleaned
    end

    # Strict outbound AI prompt scrubber: ALWAYS strips student legal full_name (even when
    # full_name == nickname, replacing with "该学员"), day-school name & class labels,
    # campus name, campus phone, all bound parent phone numbers, and any 11-digit mobile number.
    def scrub_for_ai(raw_text, student:, max_length: nil)
      text = raw_text.to_s.strip
      return "" if text.empty?

      full = student&.full_name.to_s.strip
      if full.present?
        text = text.gsub(full, safe_ai_student_label(student))
      end

      text = strip_non_name_ai_pii(text, student: student)
      max_length.present? ? text.slice(0, max_length.to_i) : text
    end

    # Neutralized outbound scrubber: strips all minor PII AND replaces both `full_name` and
    # `nickname` with `STUDENT_PLACEHOLDER` ("该学员") so cached/brand-shared prompts stay anonymous.
    def scrub_neutral(raw_text, student:, max_length: nil)
      scrubbed = scrub_for_ai(raw_text.to_s, student: student)
      return "" if scrubbed.empty?

      [ student&.full_name, student&.nickname ]
        .filter_map { |name| name.to_s.strip.presence }
        .uniq
        .sort_by { |name| -name.length }
        .each do |name|
          scrubbed = scrubbed.gsub(name, STUDENT_PLACEHOLDER)
        end

      max_length.present? ? scrubbed.slice(0, max_length.to_i) : scrubbed
    end

    # Recursively scrubs all string values inside outbound AI payloads (prompts and nested
    # context hashes/arrays) right before crossing the AiGateway adapter seam.
    def scrub_ai_payload(value, student:, neutral_student: false)
      case value
      when String
        neutral_student ? scrub_neutral(value, student: student) : scrub_for_ai(value, student: student)
      when Array
        value.map { |item| scrub_ai_payload(item, student: student, neutral_student: neutral_student) }
      when Hash
        value.each_with_object({}) do |(key, val), result|
          result[key] = scrub_ai_payload(val, student: student, neutral_student: neutral_student)
        end
      else
        value
      end
    end

    def strip_non_name_ai_pii(raw_text, student:)
      text = raw_text.to_s.strip
      return "" if text.empty?

      sensitive_school_patterns(student&.school_class).each do |sensitive|
        text = text.gsub(sensitive, SCHOOL_PLACEHOLDER)
      end
      text = text.gsub(/#{SCHOOL_PLACEHOLDER}+/, SCHOOL_PLACEHOLDER)

      if student&.campus&.name.present?
        text = text.gsub(student.campus.name, CAMPUS_PLACEHOLDER)
      end

      collect_sensitive_phones(student).each do |phone|
        text = text.gsub(phone, PHONE_PLACEHOLDER)
      end

      text.gsub(MAINLAND_MOBILE_RE, PHONE_PLACEHOLDER)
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
