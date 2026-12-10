module Acquisition
  # Canonical encoder/decoder for parent referral attribution across GuestDiagnosis (Ticket 15),
  # TrialPass (Ticket 16), and Progress Poster QR codes (Ticket 17).
  #
  # Compact alphanumeric code `rp<parent_user_id>s<student_id>` fits well inside WeChat's
  # 32-character `getwxacodeunlimit` `scene` limit and strictly omits legal names & class names.
  module ReferralResolver
    CODE_PATTERN = /\Arp(\d+)s(\d+)\z/i
    LEGACY_PATTERN = /\Aref_p(\d+)_s(\d+)\z/i

    module_function

    def encode(parent_user_id:, student_id:)
      "rp#{parent_user_id.to_i}s#{student_id.to_i}"
    end

    def resolve(referral_code: nil, scene: nil, referrer_parent_id: nil, referrer_student_id: nil)
      parent_id, student_id = extract_ids(
        referral_code: referral_code,
        scene: scene,
        referrer_parent_id: referrer_parent_id,
        referrer_student_id: referrer_student_id
      )
      return nil if parent_id.nil? || student_id.nil?

      binding_record = ParentStudentBinding
        .includes(:user, student: :campus)
        .find_by(user_id: parent_id, student_id: student_id)
      return nil if binding_record.nil?

      student = binding_record.student
      return nil if student.nil? || student.lifecycle_status == Student::ARCHIVED

      parent = binding_record.user
      relation = binding_record.relation_label.presence || "家长"
      display_label = "#{student.nickname}#{relation}"

      {
        referral_code: encode(parent_user_id: parent.id, student_id: student.id),
        parent_user: parent,
        student: student,
        campus: student.campus,
        relation_label: relation,
        referrer_display_name: display_label,
        endorsement_label: "同班家长推荐 · #{display_label}邀您体验"
      }
    end

    def extract_ids(referral_code:, scene:, referrer_parent_id:, referrer_student_id:)
      raw = referral_code.presence || scene.presence
      if raw.present?
        cleaned = raw.to_s.strip
        if (match = CODE_PATTERN.match(cleaned) || LEGACY_PATTERN.match(cleaned))
          return [ match[1].to_i, match[2].to_i ]
        end
      end

      pid = referrer_parent_id.to_i
      sid = referrer_student_id.to_i
      return [ pid, sid ] if pid.positive? && sid.positive?

      [ nil, nil ]
    end
    private_class_method :extract_ids
  end
end
