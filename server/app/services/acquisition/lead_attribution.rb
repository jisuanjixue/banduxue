module Acquisition
  # Deep domain module owning prospective-parent (GuestLead) referral attribution:
  # - Canonical `rp<parent_id>s<student_id>[c<campus_id>]` encoding/decoding (<= 32 chars for WeChat QR scenes)
  # - Unified request/param extraction into a single lightweight ReferralInput value
  # - Row-locked GuestLead upsert with immutable FIRST valid bound-parent attribution
  # - Standardized attribution snapshot attributes for GuestDiagnosis and TrialPass
  # - Privacy-safe referrer display/endorsement labels and open Campus lookup
  class LeadAttribution
    CODE_PATTERN = /\Arp(\d+)s(\d+)(?:c(\d+))?\z/i
    LEGACY_PATTERN = /\Aref_p(\d+)_s(\d+)\z/i

    ReferralInput = Data.define(:referral_code, :scene, :referrer_parent_id, :referrer_student_id) do
      def blank?
        referral_code.blank? && scene.blank? && referrer_parent_id.blank? && referrer_student_id.blank?
      end
    end

    class << self
      # Extracts a single normalized ReferralInput from Rails controller params, a Hash,
      # an existing ReferralInput, or nil. Accepts both `referral_code` and legacy `ref`.
      def from_params(raw)
        return raw if raw.is_a?(ReferralInput)
        return ReferralInput.new(referral_code: nil, scene: nil, referrer_parent_id: nil, referrer_student_id: nil) if raw.nil?

        reader = ->(key) { raw[key].presence || raw[key.to_s].presence }
        ReferralInput.new(
          referral_code: reader.call(:referral_code) || reader.call(:ref),
          scene: reader.call(:scene),
          referrer_parent_id: reader.call(:referrer_parent_id),
          referrer_student_id: reader.call(:referrer_student_id)
        )
      end

      def encode(parent_user_id:, student_id:, campus_id: nil)
        base = "rp#{parent_user_id.to_i}s#{student_id.to_i}"
        cid = campus_id.to_i
        cid.positive? ? "#{base}c#{cid}" : base
      end

      def display_label(nickname:, relation_label:)
        nick = nickname.to_s.strip.presence || "同班学员"
        rel = relation_label.to_s.strip.presence || "家长"
        "#{nick}#{rel}"
      end

      def endorsement_label(label)
        "同班家长推荐 · #{label}邀您体验"
      end

      # Resolves a ReferralInput (or raw Hash/params) to a verified non-archived Student + bound Parent.
      # Silently returns nil for malformed, archived, unbound, or campus-mismatched codes.
      def resolve(referral)
        input = from_params(referral)
        return nil if input.blank?

        parent_id, student_id, scene_campus_id = extract_ids(input)
        return nil if parent_id.nil? || student_id.nil?

        binding_record = ParentStudentBinding
          .includes(:user, student: :campus)
          .find_by(user_id: parent_id, student_id: student_id)
        return nil if binding_record.nil?

        student = binding_record.student
        return nil if student.nil? || student.lifecycle_status == Student::ARCHIVED
        return nil if scene_campus_id.present? && student.campus_id != scene_campus_id

        parent = binding_record.user
        relation = binding_record.relation_label.presence || "家长"
        label = display_label(nickname: student.nickname, relation_label: relation)

        {
          referral_code: encode(parent_user_id: parent.id, student_id: student.id, campus_id: scene_campus_id),
          parent_user: parent,
          student: student,
          campus: student.campus,
          relation_label: relation,
          referrer_display_name: label,
          endorsement_label: endorsement_label(label)
        }
      end

      # Upserts a GuestLead keyed uniquely by normalized phone_number and atomically locks
      # the FIRST valid bound-parent referrer attribution. Later visits NEVER overwrite it.
      def record_authorization!(user:, referral: nil, resolved_ref: :unset)
        resolved = resolved_ref == :unset ? resolve(referral) : resolved_ref
        normalized_phone = User.normalize_phone(user.phone_number)
        now = Time.current

        ActiveRecord::Base.transaction(requires_new: true) do
          lead = GuestLead.lock.find_by(phone_number: normalized_phone)
          if lead.present?
            updates = {}
            updates[:user_id] = user.id if lead.user_id.nil?
            apply_first_referrer_if_unclaimed!(lead: lead, resolved_ref: resolved, updates: updates, now: now)
            lead.update!(updates) if updates.any?
            lead
          else
            attrs = {
              phone_number: normalized_phone,
              user: user,
              diagnosis_quota_limit: GuestLead::FREE_DIAGNOSIS_QUOTA,
              authorized_at: now
            }
            if resolved.present?
              attrs.merge!(
                referrer_parent_user_id: resolved[:parent_user].id,
                referrer_student_id: resolved[:student].id,
                referrer_campus_id: resolved[:campus]&.id,
                referrer_relation_label: resolved[:relation_label],
                referral_code: resolved[:referral_code],
                first_referred_at: now
              )
            end
            GuestLead.create!(attrs)
          end
        end
      rescue ActiveRecord::RecordNotUnique
        ActiveRecord::Base.transaction(requires_new: true) do
          lead = GuestLead.lock.find_by!(phone_number: normalized_phone)
          updates = {}
          updates[:user_id] = user.id if lead.user_id.nil?
          apply_first_referrer_if_unclaimed!(lead: lead, resolved_ref: resolved, updates: updates, now: now)
          lead.update!(updates) if updates.any?
          lead
        end
      end

      # Canonical referrer attribution snapshot columns copied onto GuestDiagnosis and TrialPass.
      def snapshot_attributes(lead, include_code: false)
        attrs = {
          referrer_parent_user_id: lead.referrer_parent_user_id,
          referrer_student_id: lead.referrer_student_id,
          referrer_campus_id: lead.referrer_campus_id
        }
        if include_code
          attrs[:referrer_relation_label] = lead.referrer_relation_label
          attrs[:referral_code] = lead.referral_code
        end
        attrs
      end

      # Shared open-Campus selector payload used by Guest landing and TrialPass views
      # (breaks the bidirectional cycle between GuestDiagnosisService and TrialPassService).
      def open_campuses_payload(preferred_campus_id: nil)
        campuses = Campus.where(status: "open").ordered.to_a
        default_id =
          if preferred_campus_id.present? && campuses.any? { |c| c.id == preferred_campus_id.to_i }
            preferred_campus_id.to_i
          else
            campuses.first&.id
          end

        {
          campuses: campuses.map { |c| Acquisition::Serializers.open_campus(c) },
          default_campus_id: default_id
        }
      end

      private

      def extract_ids(input)
        raw = input.referral_code.presence || input.scene.presence
        if raw.present?
          cleaned = raw.to_s.strip
          if (match = CODE_PATTERN.match(cleaned))
            cid = match[3].present? ? match[3].to_i : nil
            return [ match[1].to_i, match[2].to_i, cid ]
          elsif (match = LEGACY_PATTERN.match(cleaned))
            return [ match[1].to_i, match[2].to_i, nil ]
          end
        end

        pid = input.referrer_parent_id.to_i
        sid = input.referrer_student_id.to_i
        return [ pid, sid, nil ] if pid.positive? && sid.positive?

        [ nil, nil, nil ]
      end

      def apply_first_referrer_if_unclaimed!(lead:, resolved_ref:, updates:, now:)
        return if lead.referrer_parent_user_id.present? || resolved_ref.nil?

        updates[:referrer_parent_user_id] = resolved_ref[:parent_user].id
        updates[:referrer_student_id] = resolved_ref[:student].id
        updates[:referrer_campus_id] = resolved_ref[:campus]&.id
        updates[:referrer_relation_label] = resolved_ref[:relation_label]
        updates[:referral_code] = resolved_ref[:referral_code]
        updates[:first_referred_at] = now
      end
    end
  end
end
