module Acquisition
  # Deep domain module owning the prospective-parent (Guest) experience:
  # - First-referrer attribution locking on authorization & landing
  # - Atomic cross-device 2-run free AI GuestDiagnosis quota enforcement
  # - Async vision diagnosis execution via Ai::AsyncTaskRunner (15s timeout + moderation)
  # - Real-time Manager prospective leads feed with full phone, diagnosis summary & referrer
  class GuestDiagnosisService
    class << self
      def landing(user: nil, referral: nil)
        incoming_ref = Acquisition::LeadAttribution.resolve(referral)

        if user.present?
          lead = Acquisition::LeadAttribution.record_authorization!(user: user, resolved_ref: incoming_ref)
          reloaded_lead = GuestLead.with_associations.find(lead.id)
          diagnoses = reloaded_lead.guest_diagnoses.sort_by { |d| [ d.created_at || Time.at(0), d.id ] }.reverse
          trial_passes = TrialPass.with_associations.where(guest_lead_id: reloaded_lead.id).recent_first.to_a
          campus_info = Acquisition::LeadAttribution.open_campuses_payload(
            preferred_campus_id: reloaded_lead.referrer_campus_id || incoming_ref&.dig(:campus)&.id
          )

          {
            authenticated: true,
            phone_masked: reloaded_lead.masked_phone,
            quota_limit: reloaded_lead.diagnosis_quota_limit,
            used_count: reloaded_lead.diagnosis_used_count,
            remaining_quota: reloaded_lead.remaining_quota,
            quota_exhausted: reloaded_lead.quota_exhausted?,
            referrer: Acquisition::Serializers.referrer_banner_from_lead(reloaded_lead) ||
              Acquisition::Serializers.referrer_banner_from_resolved(incoming_ref),
            lead: Acquisition::Serializers.guest_lead_for_guest(reloaded_lead),
            diagnoses: diagnoses.map { |d| Acquisition::Serializers.guest_diagnosis(d) },
            campuses: campus_info[:campuses],
            default_campus_id: campus_info[:default_campus_id],
            trial_passes: trial_passes.map { |p| Acquisition::Serializers.trial_pass_for_guest(p) }
          }
        else
          campus_info = Acquisition::LeadAttribution.open_campuses_payload(
            preferred_campus_id: incoming_ref&.dig(:campus)&.id
          )

          {
            authenticated: false,
            phone_masked: nil,
            quota_limit: GuestLead::FREE_DIAGNOSIS_QUOTA,
            used_count: 0,
            remaining_quota: GuestLead::FREE_DIAGNOSIS_QUOTA,
            quota_exhausted: false,
            referrer: Acquisition::Serializers.referrer_banner_from_resolved(incoming_ref),
            lead: nil,
            diagnoses: [],
            campuses: campus_info[:campuses],
            default_campus_id: campus_info[:default_campus_id],
            trial_passes: []
          }
        end
      end

      def guest_index(user:)
        lead = Acquisition::LeadAttribution.record_authorization!(user: user)
        reloaded = GuestLead.with_associations.find(lead.id)
        diagnoses = reloaded.guest_diagnoses.sort_by { |d| [ d.created_at || Time.at(0), d.id ] }.reverse

        {
          lead: Acquisition::Serializers.guest_lead_for_guest(reloaded),
          diagnoses: diagnoses.map { |d| Acquisition::Serializers.guest_diagnosis(d) }
        }
      end

      def guest_show(user:, diagnosis_id:)
        lead = Acquisition::LeadAttribution.record_authorization!(user: user)
        reloaded_lead = GuestLead.with_associations.find(lead.id)
        diagnosis = reloaded_lead.guest_diagnoses.with_associations.find(diagnosis_id)

        {
          lead: Acquisition::Serializers.guest_lead_for_guest(reloaded_lead),
          diagnosis: Acquisition::Serializers.guest_diagnosis(diagnosis)
        }
      end

      def submit_diagnosis!(user:, access:, uploaded_file:, child_grade: nil, referral: nil)
        lead = Acquisition::LeadAttribution.record_authorization!(
          user: user,
          referral: referral
        )

        # Fast-fail BEFORE image moderation or AI gateway calls when free quota or total attempts are exhausted.
        ensure_diagnosis_quota_available!(lead)

        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先拍摄或上传包含孩子错题/试卷的清晰照片")
        end

        parsed_grade = parse_optional_grade!(child_grade)

        # Moderate & store photo privately under guest's own user ownership (student_id: nil, campus_id: nil).
        asset = Media::PrivateMediaUploader.call(
          user: user,
          access: access,
          uploaded_file: uploaded_file,
          category: "guest_diagnosis",
          student_id: nil,
          campus_id: nil
        )

        diagnosis = nil
        begin
          ActiveRecord::Base.transaction do
            locked_lead = GuestLead.lock.find(lead.id)
            ensure_diagnosis_quota_available!(locked_lead)

            locked_lead.update!(diagnosis_used_count: locked_lead.diagnosis_used_count + 1)
            diagnosis = locked_lead.guest_diagnoses.create!(
              user: user,
              phone_number: locked_lead.phone_number,
              media_asset: asset,
              status: GuestDiagnosis::STATUS_QUEUED,
              child_grade: parsed_grade,
              **Acquisition::LeadAttribution.snapshot_attributes(locked_lead)
            )
          end
        rescue StandardError
          # Clean up orphaned private MediaAsset on any failure before diagnosis commit.
          asset.destroy if asset.persisted? && !GuestDiagnosis.exists?(media_asset_id: asset.id)
          raise
        end

        Acquisition::GuestDiagnosisJob.perform_later(guest_diagnosis_id: diagnosis.id)

        reloaded_lead = GuestLead.with_associations.find(lead.id)
        reloaded_diag = GuestDiagnosis.with_associations.find(diagnosis.id)
        {
          lead: Acquisition::Serializers.guest_lead_for_guest(reloaded_lead),
          diagnosis: Acquisition::Serializers.guest_diagnosis(reloaded_diag)
        }
      end

      # Executed by Acquisition::GuestDiagnosisJob via Ai::AsyncTaskRunner.
      def execute_ai_diagnosis!(guest_diagnosis_id:)
        Ai::AsyncTaskRunner.run(
          model_class: GuestDiagnosis,
          record_id: guest_diagnosis_id,
          claim_from_status: GuestDiagnosis::STATUS_QUEUED,
          expected_status: GuestDiagnosis::STATUS_PROCESSING,
          includes: [ :guest_lead, :user, :media_asset ],
          log_tag: "Acquisition::GuestDiagnosisService",
          before_ai: ->(diagnosis) {
            asset = diagnosis.media_asset
            unless asset&.file&.attached?
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                write_failed_and_refund!(
                  locked: locked,
                  code: "missing_media",
                  message: "错题照片未成功保存，请重新拍照上传。",
                  refund_quota: true
                )
              end
            end

            {
              bytes: asset.file.download,
              filename: asset.file.filename.to_s,
              content_type: asset.file.content_type.presence || "image/jpeg"
            }
          },
          ai_call: ->(diagnosis, image_payload) {
            AiGateway.analyze_study_images(
              task: :guest_diagnosis,
              images: [ image_payload ],
              prompt: build_diagnosis_prompt(child_grade: diagnosis.child_grade),
              context: {
                grade: diagnosis.child_grade
              }
            )
          },
          parse_result: ->(diagnosis, raw_result, _prep) {
            parse_diagnosis_result(raw_result, fallback_grade: diagnosis.child_grade)
          },
          moderate_texts: ->(_diagnosis, parsed, _prep) {
            [
              parsed[:subject],
              parsed[:mistake_summary],
              parsed[:cause_analysis],
              parsed[:home_guidance],
              *parsed[:weak_knowledge_points]
            ]
          },
          moderation_context: ->(diagnosis, _prep) {
            {
              user: diagnosis.user,
              campus_id: diagnosis.referrer_campus_id
            }
          },
          on_commit: ->(locked, parsed, _extra, _prep) {
            now = Time.current
            locked.update!(
              status: GuestDiagnosis::STATUS_SUCCEEDED,
              child_grade: parsed[:child_grade],
              subject: parsed[:subject],
              weak_knowledge_points: parsed[:weak_knowledge_points],
              mistake_summary: parsed[:mistake_summary],
              cause_analysis: parsed[:cause_analysis],
              home_guidance: parsed[:home_guidance],
              error_code: nil,
              error_message: nil,
              completed_at: now
            )

            lead = GuestLead.lock.find(locked.guest_lead_id)
            lead.update!(
              latest_grade: parsed[:child_grade] || lead.latest_grade,
              latest_subject: parsed[:subject].presence || lead.latest_subject,
              latest_weak_points_summary: Array(parsed[:weak_knowledge_points]).first(3).join("、").slice(0, 120),
              last_diagnosed_at: now
            )
          },
          on_failure: ->(locked, failure_kind, error, _prep) {
            code, message, refund = diagnosis_failure_for(failure_kind: failure_kind, error: error)
            write_failed_and_refund!(locked: locked, code: code, message: message, refund_quota: refund)
          }
        )
      end

      # Manager prospective leads feed (Manager Tab 3 `试托线索` lower half).
      # Pushes both summary tallies and filter predicates into PostgreSQL so only
      # matched leads preload guest_diagnoses and ActiveStorage blobs.
      def manager_index(access:, referral_type: nil, diagnosed_only: false)
        access.require_manager!(message: "仅管理员视角可查看潜客手机号诊断线索")

        base_scope = access.guest_leads
        total_leads_count, diagnosed_leads_count, referred_leads_count, quota_exhausted_count = base_scope.pick(
          Arel.sql("COUNT(*)"),
          Arel.sql("COUNT(*) FILTER (WHERE guest_leads.last_diagnosed_at IS NOT NULL OR guest_leads.diagnosis_used_count > 0)"),
          Arel.sql("COUNT(*) FILTER (WHERE guest_leads.referrer_parent_user_id IS NOT NULL)"),
          Arel.sql("COUNT(*) FILTER (WHERE guest_leads.diagnosis_used_count >= guest_leads.diagnosis_quota_limit)")
        )

        filtered_scope = base_scope
        case referral_type.to_s.strip
        when "referred"
          filtered_scope = filtered_scope.where.not(referrer_parent_user_id: nil)
        when "organic"
          filtered_scope = filtered_scope.where(referrer_parent_user_id: nil)
        end

        if ActiveModel::Type::Boolean.new.cast(diagnosed_only)
          filtered_scope = filtered_scope.where(
            "guest_leads.last_diagnosed_at IS NOT NULL OR guest_leads.diagnosis_used_count > 0"
          )
        end

        filtered = filtered_scope.with_associations.recent_activity_first.to_a

        {
          summary: {
            total_leads_count: total_leads_count.to_i,
            diagnosed_leads_count: diagnosed_leads_count.to_i,
            referred_leads_count: referred_leads_count.to_i,
            quota_exhausted_count: quota_exhausted_count.to_i
          },
          guest_leads: filtered.map { |lead| Acquisition::Serializers.guest_lead_for_manager(lead) }
        }
      end

      private

      def ensure_diagnosis_quota_available!(lead)
        if lead.quota_exhausted? || lead.guest_diagnoses.count >= GuestLead::MAX_TOTAL_DIAGNOSIS_ATTEMPTS
          raise_quota_exhausted!(lead)
        end
      end

      def raise_quota_exhausted!(lead)
        raise DomainError.new(
          code: "guest_diagnosis_quota_exhausted",
          message: "该手机号的 #{lead.diagnosis_quota_limit} 次免费 AI 访客诊断配额已用完，欢迎直接领取线下《试托体验卡》实地体验！",
          details: {
            used_count: lead.diagnosis_used_count,
            quota_limit: lead.diagnosis_quota_limit,
            remaining_quota: 0,
            show_trial_pass_guide: true
          }
        )
      end

      def parse_optional_grade!(raw_grade)
        Input::IntegerRange.parse!(
          raw_grade,
          min: 1,
          max: 6,
          allow_blank: true,
          default: nil,
          code: "invalid_grade",
          message: "请选择 1 至 6 年级"
        )
      end

      def build_diagnosis_prompt(child_grade:)
        grade_hint = child_grade ? "#{child_grade} 年级小学生" : "1–6 年级小学生"
        <<~PROMPT.strip
          你是伴读学小学晚托习惯与错题整理顾问。请识别这张#{grade_hint}的作业/试卷错题照片，输出通俗易懂、温暖客观的薄弱点分析与居家习惯建议。
          严格返回 JSON 对象：
          {"subject":"语文/数学/英语","estimated_grade":3,"weak_knowledge_points":["知识点1","知识点2"],"mistake_summary":"80字以内错题表现摘要","cause_analysis":"120字以内通俗错因分析","home_guidance":"120字以内家长居家陪伴改进建议"}。
          严禁出现学科培训促销、购课或制造焦虑的营销话术，聚焦作业习惯、审题与订正方法。
        PROMPT
      end

      def parse_diagnosis_result(raw_result, fallback_grade:)
        hash = raw_result.is_a?(Hash) ? raw_result.deep_symbolize_keys : {}
        summary = hash[:mistake_summary].to_s.strip
        cause = hash[:cause_analysis].to_s.strip
        guidance = hash[:home_guidance].to_s.strip
        if summary.empty? || cause.empty?
          raise AiGateway::InvalidResponseError, "AI 未能识别出清晰的错题薄弱点，请重新拍摄清晰照片"
        end

        raw_subject = hash[:subject].to_s.strip
        subject = MistakeRecord::SUBJECTS.include?(raw_subject) ? raw_subject : "数学"

        est_grade = hash[:estimated_grade].to_s.to_i
        child_grade = fallback_grade || (est_grade.between?(1, 6) ? est_grade : nil)

        points = Array(hash[:weak_knowledge_points])
          .map { |t| t.to_s.strip.slice(0, 24) }
          .reject(&:empty?)
          .uniq
          .first(6)
        points = [ "#{child_grade || 3}年级#{subject}巩固" ] if points.empty?

        {
          subject: subject,
          child_grade: child_grade,
          weak_knowledge_points: points,
          mistake_summary: summary.slice(0, 500),
          cause_analysis: cause.slice(0, 600),
          home_guidance: guidance.presence&.slice(0, 600) || "建议每天预留 5 分钟引导孩子先复盘同类错题再开始当日作业，养成自主检查习惯。"
        }
      end

      def diagnosis_failure_for(failure_kind:, error:)
        case failure_kind
        when :timeout
          [ "ai_timeout", "AI 诊断响应超过 #{AiGateway.timeout_seconds} 秒超时，本次未扣减免费配额，请重新拍照或稍后再试。", true ]
        when :content_safety
          [ "content_safety", "#{error.message}，请更换清晰规范的作业错题照片重试。", false ]
        else
          msg =
            if error.is_a?(AiGateway::InvalidResponseError) && error.message.present?
              "#{error.message}，本次未扣减免费配额。"
            else
              "AI 错题诊断服务暂时繁忙，本次未扣减免费配额，请稍后重试。"
            end
          [ "ai_error", msg, true ]
        end
      end

      def write_failed_and_refund!(locked:, code:, message:, refund_quota:)
        locked.update!(
          status: GuestDiagnosis::STATUS_FAILED,
          error_code: code.to_s.slice(0, 40),
          error_message: message.to_s.slice(0, 200),
          completed_at: Time.current
        )
        return unless refund_quota

        lead = GuestLead.lock.find(locked.guest_lead_id)
        if lead.diagnosis_used_count.positive?
          lead.update!(diagnosis_used_count: lead.diagnosis_used_count - 1)
        end
      end
    end
  end
end
