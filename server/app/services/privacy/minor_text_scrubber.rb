module Privacy
  # Deep in-process privacy module that defensively scrubs minor-identifying PII
  # (legal full name, day-school name, and Chinese/numeric class labels) from free-text
  # excerpts before they are rendered into shareable progress posters or referral cards.
  module MinorTextScrubber
    CHINESE_GRADES = %w[一 二 三 四 五 六].freeze
    DEFAULT_MAX_LENGTH = 72
    SCHOOL_PLACEHOLDER = "校内"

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

    def sensitive_school_patterns(school_class)
      return [] if school_class.nil?

      grade = school_class.grade.to_i
      class_num = school_class.class_number.to_i
      valid_grade = grade.between?(1, CHINESE_GRADES.size)
      chinese_grade = valid_grade ? CHINESE_GRADES[grade - 1] : nil
      school_name = school_class.school_name.presence

      patterns = [
        school_class.respond_to?(:display_name) ? school_class.display_name.presence : nil,
        school_name && chinese_grade && class_num.positive? ? "#{school_name}#{chinese_grade}年级#{class_num}班" : nil,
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
