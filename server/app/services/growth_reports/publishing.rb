module GrowthReports
  # Deep domain module owning the complete Weekly/Monthly GrowthReport lifecycle:
  # - On-demand & scheduled batch draft generation for in_care students
  # - 15s AI summary generation with standard-template fallback
  # - Tutor manual handwriting sample replacement & text refinement
  # - Strict human-in-the-loop confirm_send! gate + WeChat Service Account template push
  # - Bound-parent read-only views (including expired students)
  class Publishing
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可生成或发送新的成长报告"

    class << self
      def staff_index(access:, student_id:)
        student = access.load_staff_student!(student_id)
        reports = student.growth_reports.with_associations.recent_first.limit(20)
        samples = GrowthReports::Aggregator.sent_handwriting_samples(student: student)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          growth_reports: reports.map { |r| GrowthReports::Serializers.growth_report(r) },
          handwriting_samples: samples.map { |p| GrowthReports::Serializers.handwriting_sample(p) }
        }
      end

      def staff_show(access:, student_id:, report_id:)
        student = access.load_staff_student!(student_id)
        report = student.growth_reports.with_associations.find(report_id)
        samples = GrowthReports::Aggregator.sent_handwriting_samples(student: student)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          growth_report: GrowthReports::Serializers.growth_report(report),
          handwriting_samples: samples.map { |p| GrowthReports::Serializers.handwriting_sample(p) }
        }
      end

      def generate_draft!(access:, actor:, student_id:, period_type: GrowthReport::PERIOD_WEEKLY, reference_date: Date.current, period_start_on: nil, period_end_on: nil)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        type, start_on, end_on = GrowthReports::Aggregator.resolve_period(
          period_type: period_type,
          reference_date: reference_date,
          period_start_on: period_start_on,
          period_end_on: period_end_on
        )

        report = upsert_and_enqueue_draft!(
          student: student,
          period_type: type,
          period_start_on: start_on,
          period_end_on: end_on,
          actor: actor
        )

        samples = GrowthReports::Aggregator.sent_handwriting_samples(student: student)
        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          growth_report: GrowthReports::Serializers.growth_report(reload_report(report.id)),
          handwriting_samples: samples.map { |p| GrowthReports::Serializers.handwriting_sample(p) }
        }
      end

      # Scheduled batch draft generator (weekly Friday / monthly month-end) for all in_care students.
      # NEVER transitions reports to `sent` and NEVER pushes parent notifications.
      def batch_generate_scheduled!(period_type: GrowthReport::PERIOD_WEEKLY, reference_date: Date.current)
        type, start_on, end_on = GrowthReports::Aggregator.resolve_period(
          period_type: period_type,
          reference_date: reference_date
        )

        created_ids = []
        Student.in_care(today: reference_date).includes(:campus).find_each do |student|
          next if GrowthReport.exists?(
            student_id: student.id,
            period_type: type,
            period_start_on: start_on,
            period_end_on: end_on
          )

          begin
            report = upsert_and_enqueue_draft!(
              student: student,
              period_type: type,
              period_start_on: start_on,
              period_end_on: end_on,
              actor: nil
            )
            created_ids << report.id
          rescue DomainError, ActiveRecord::RecordNotUnique => e
            Rails.logger.warn("[GrowthReports::Publishing] batch skipped student_id=#{student.id}: #{e.message}")
          end
        end

        { period_type: type, period_start_on: start_on.iso8601, period_end_on: end_on.iso8601, generated_count: created_ids.size }
      end

      # Invoked by GrowthReports::GenerateDraftJob under Solid Queue via Ai::AsyncTaskRunner.
      def execute_ai_draft!(growth_report_id:)
        Ai::AsyncTaskRunner.run(
          model_class: GrowthReport,
          record_id: growth_report_id,
          expected_status: GrowthReport::STATUS_AI_GENERATING,
          includes: [ :campus, :operator_user, { student: [ :campus, :school_class, :bound_parents, { care_group: :lead_tutor_user } ] } ],
          log_tag: "GrowthReports::Publishing",
          before_ai: ->(report) {
            unless report.student&.in_care_on?(today: Date.current)
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                locked.update!(
                  status: GrowthReport::STATUS_AI_FALLBACK,
                  ai_fallback_reason: "student_not_in_care",
                  ai_fallback_message: IN_CARE_REQUIRED_MESSAGE.slice(0, 200)
                )
              end
            end

            (report.stats_snapshot || {}).deep_symbolize_keys
          },
          ai_call: ->(report, stats) {
            student = report.student
            prompt = GrowthReports::Aggregator.build_ai_prompt(
              student: student,
              period_type: report.period_type,
              period_start_on: report.period_start_on,
              period_end_on: report.period_end_on,
              stats: stats
            )

            AiGateway.compose_educational_content(
              task: :growth_report,
              prompt: prompt,
              context: {
                student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student),
                grade: student.grade,
                period_type: report.period_type,
                attendance_days: stats[:attendance_days],
                avg_daily_duration_minutes: stats[:avg_daily_duration_minutes],
                previous_avg_daily_duration_minutes: stats[:previous_avg_daily_duration_minutes],
                mastered_mistakes_count: stats[:mastered_mistakes_count],
                earned_habit_points: stats[:earned_habit_points]
              },
              response_format: :json
            )
          },
          parse_result: ->(_report, ai_result, _stats) {
            data = ai_result[:data].is_a?(Hash) ? ai_result[:data] : {}
            summary = (data[:summary] || data["summary"]).to_s.strip
            advice = (data[:advice] || data["advice"]).to_s.strip
            raise AiGateway::InvalidResponseError, "AI 生成成长报告评语为空" if summary.empty?

            { summary: summary, advice: advice }
          },
          moderate_texts: ->(_report, parsed, _stats) {
            [ parsed[:summary], parsed[:advice] ]
          },
          moderation_context: ->(report, _stats) {
            {
              user: report.operator_user,
              student: report.student,
              campus_id: report.campus_id,
              allow_deferred_when_no_openid: true
            }
          },
          on_commit: ->(locked, parsed, _extra, _stats) {
            locked.update!(
              status: GrowthReport::STATUS_READY_FOR_REVIEW,
              ai_summary: parsed[:summary].slice(0, 1500),
              ai_advice: parsed[:advice].presence&.slice(0, 1000) || GrowthReports::Aggregator::DEFAULT_ADVICE,
              ai_fallback_reason: nil,
              ai_fallback_message: nil,
              used_standard_template: false
            )
          },
          on_failure: ->(locked, failure_kind, error, _stats) {
            reason, message = growth_fallback_for(failure_kind: failure_kind, error: error)
            locked.update!(
              status: GrowthReport::STATUS_AI_FALLBACK,
              ai_fallback_reason: reason,
              ai_fallback_message: message.to_s.slice(0, 200)
            )
          }
        )
      end

      def retry_ai!(access:, actor:, student_id:, report_id:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        report = nil
        ActiveRecord::Base.transaction do
          report = student.growth_reports.lock.find(report_id)
          ensure_not_sent!(report)

          report.update!(
            status: GrowthReport::STATUS_AI_GENERATING,
            ai_fallback_reason: nil,
            ai_fallback_message: nil,
            operator_user: actor
          )
        end

        GrowthReports::GenerateDraftJob.perform_later(growth_report_id: report.id)
        staff_show(access: access, student_id: student.id, report_id: report.id)
      end

      def apply_standard_template!(access:, actor:, student_id:, report_id:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        report = nil
        ActiveRecord::Base.transaction do
          report = student.growth_reports.lock.find(report_id)
          ensure_not_sent!(report)

          stats = (report.stats_snapshot || {}).deep_symbolize_keys
          template = GrowthReports::Aggregator.standard_template(
            student: student,
            period_type: report.period_type,
            stats: stats
          )

          report.update!(
            status: GrowthReport::STATUS_READY_FOR_REVIEW,
            ai_summary: template[:summary],
            ai_advice: template[:advice],
            used_standard_template: true,
            ai_fallback_reason: nil,
            ai_fallback_message: nil,
            operator_user: actor
          )
        end

        staff_show(access: access, student_id: student.id, report_id: report.id)
      end

      def update_draft!(access:, actor:, student_id:, report_id:, attributes:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        report = student.growth_reports.find(report_id)
        ensure_not_sent!(report)

        updates = build_draft_updates!(student: student, report: report, actor: actor, attributes: attributes)

        ActiveRecord::Base.transaction do
          locked = student.growth_reports.lock.find(report_id)
          ensure_not_sent!(locked)
          ensure_distinct_handwriting_slots!(report: locked, updates: updates)

          if updates[:ai_summary].present? &&
             [ GrowthReport::STATUS_AI_FALLBACK, GrowthReport::STATUS_AI_GENERATING ].include?(locked.status)
            updates[:status] = GrowthReport::STATUS_READY_FOR_REVIEW
            updates[:ai_fallback_reason] = nil
            updates[:ai_fallback_message] = nil
          end

          locked.update!(updates)
        end

        staff_show(access: access, student_id: student.id, report_id: report.id)
      end

      def confirm_send!(access:, actor:, student_id:, report_id:, attributes: {})
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        report = student.growth_reports.find(report_id)
        ensure_not_sent!(report)

        # Resolve handwriting samples & moderate text outside DB row lock to avoid holding
        # locks across WeChat HTTP requests.
        updates = build_draft_updates!(
          student: student,
          report: report,
          actor: actor,
          attributes: attributes,
          moderate_texts: false
        )
        candidate_summary = (updates.key?(:ai_summary) ? updates[:ai_summary] : report.ai_summary).to_s.strip
        candidate_advice = (updates.key?(:ai_advice) ? updates[:ai_advice] : report.ai_advice).to_s.strip
        if candidate_summary.present? || candidate_advice.present?
          Security::ContentModerationGuard.verify_texts!(
            values: [ candidate_summary, candidate_advice ],
            user: actor,
            student: student,
            campus_id: student.campus_id
          )
        end

        locked = nil
        ActiveRecord::Base.transaction do
          locked = student.growth_reports.lock.find(report_id)
          ensure_not_sent!(locked)

          if locked.status == GrowthReport::STATUS_AI_GENERATING
            raise DomainError.new(
              code: "growth_report_still_generating",
              message: "成长报告仍在 AI 生成中，请等待生成完成、改用标准模板或手动编辑后再确认发送"
            )
          end

          ensure_distinct_handwriting_slots!(report: locked, updates: updates)

          final_summary = (updates.key?(:ai_summary) ? updates[:ai_summary] : locked.ai_summary).to_s.strip
          final_advice = (updates.key?(:ai_advice) ? updates[:ai_advice] : locked.ai_advice).to_s.strip
          if final_summary.empty?
            raise DomainError.new(
              code: "incomplete_growth_report",
              message: "发送前请先完善成长总结评语（可点击 AI 重试或套用标准评语模板）"
            )
          end

          if final_summary != candidate_summary || final_advice != candidate_advice
            Security::ContentModerationGuard.verify_texts!(
              values: [ final_summary, final_advice ],
              user: actor,
              student: student,
              campus_id: student.campus_id
            )
          end

          locked.update!(
            updates.merge(
              status: GrowthReport::STATUS_SENT,
              ai_summary: final_summary,
              ai_advice: final_advice.presence || GrowthReports::Aggregator::DEFAULT_ADVICE,
              ai_fallback_reason: nil,
              ai_fallback_message: nil,
              operator_user: actor,
              sent_by_user: actor,
              sent_at: Time.current
            )
          )
        end

        GrowthReports::SendNotificationJob.perform_later(growth_report_id: locked.id)
        staff_show(access: access, student_id: student.id, report_id: locked.id)
      end

      def parent_index(access:, student_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        reports = student.growth_reports.sent.with_associations.recent_first.limit(20)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: GrowthReports::Serializers.expired_readonly_notice(student),
          growth_reports: reports.map { |r| GrowthReports::Serializers.growth_report(r) }
        }
      end

      def parent_show(access:, student_id:, report_id:)
        student, _binding = access.authorize_parent_student_binding!(student_id)
        report = student.growth_reports.sent.with_associations.find(report_id)

        {
          student: Students::Serializer.brief(student, today: Date.current, include_contact_phone: true),
          readonly_expired_notice: GrowthReports::Serializers.expired_readonly_notice(student),
          growth_report: GrowthReports::Serializers.growth_report(report)
        }
      end

      private

      def upsert_and_enqueue_draft!(student:, period_type:, period_start_on:, period_end_on:, actor:)
        stats = GrowthReports::Aggregator.aggregate_stats(
          student: student,
          period_start_on: period_start_on,
          period_end_on: period_end_on
        )
        samples = GrowthReports::Aggregator.sent_handwriting_samples(student: student)
        early_sample, latest_sample = GrowthReports::Aggregator.auto_pair_handwriting_samples(
          samples: samples,
          period_end_on: period_end_on
        )

        title = "#{student.nickname} · #{GrowthReport.period_label_for(period_type)}（#{period_start_on.strftime('%m-%d')}~#{period_end_on.strftime('%m-%d')}）"
        draft_attrs = {
          status: GrowthReport::STATUS_AI_GENERATING,
          title: title,
          stats_snapshot: stats,
          early_handwriting_photo_id: early_sample&.id,
          early_handwriting_media_asset_id: early_sample&.media_asset_id,
          early_handwriting_date: early_sample&.daily_report&.report_date,
          latest_handwriting_photo_id: latest_sample&.id,
          latest_handwriting_media_asset_id: latest_sample&.media_asset_id,
          latest_handwriting_date: latest_sample&.daily_report&.report_date,
          ai_fallback_reason: nil,
          ai_fallback_message: nil
        }

        report = upsert_draft_record!(
          student: student,
          period_type: period_type,
          period_start_on: period_start_on,
          period_end_on: period_end_on,
          draft_attrs: draft_attrs,
          actor: actor
        )

        GrowthReports::GenerateDraftJob.perform_later(growth_report_id: report.id)
        report
      end

      def upsert_draft_record!(student:, period_type:, period_start_on:, period_end_on:, draft_attrs:, actor:)
        ActiveRecord::Base.transaction(requires_new: true) do
          existing = GrowthReport.lock.find_by(
            student_id: student.id,
            period_type: period_type,
            period_start_on: period_start_on,
            period_end_on: period_end_on
          )

          if existing.present?
            ensure_not_sent!(existing)
            existing.update!(draft_attrs.merge(operator_user: actor || existing.operator_user))
            existing
          else
            GrowthReport.create!(
              draft_attrs.merge(
                campus_id: student.campus_id,
                student_id: student.id,
                period_type: period_type,
                period_start_on: period_start_on,
                period_end_on: period_end_on,
                operator_user: actor
              )
            )
          end
        end
      rescue ActiveRecord::RecordNotUnique
        ActiveRecord::Base.transaction(requires_new: true) do
          existing = GrowthReport.lock.find_by!(
            student_id: student.id,
            period_type: period_type,
            period_start_on: period_start_on,
            period_end_on: period_end_on
          )
          ensure_not_sent!(existing)
          existing.update!(draft_attrs.merge(operator_user: actor || existing.operator_user))
          existing
        end
      end

      def build_draft_updates!(student:, report:, actor:, attributes:, moderate_texts: true)
        updates = { operator_user: actor }
        texts_to_moderate = []

        if attributes.key?(:ai_summary)
          val = attributes[:ai_summary].to_s.strip
          updates[:ai_summary] = val
          texts_to_moderate << val
        end
        if attributes.key?(:ai_advice)
          val = attributes[:ai_advice].to_s.strip
          updates[:ai_advice] = val
          texts_to_moderate << val
        end

        if moderate_texts && texts_to_moderate.any?
          Security::ContentModerationGuard.verify_texts!(
            values: texts_to_moderate,
            user: actor,
            student: student,
            campus_id: student.campus_id
          )
        end

        if attributes.key?(:early_handwriting_photo_id)
          sample = resolve_student_handwriting_sample!(student: student, photo_id: attributes[:early_handwriting_photo_id])
          updates[:early_handwriting_photo_id] = sample&.id
          updates[:early_handwriting_media_asset_id] = sample&.media_asset_id
          updates[:early_handwriting_date] = sample&.daily_report&.report_date
        end

        if attributes.key?(:latest_handwriting_photo_id)
          sample = resolve_student_handwriting_sample!(student: student, photo_id: attributes[:latest_handwriting_photo_id])
          updates[:latest_handwriting_photo_id] = sample&.id
          updates[:latest_handwriting_media_asset_id] = sample&.media_asset_id
          updates[:latest_handwriting_date] = sample&.daily_report&.report_date
        end

        ensure_distinct_handwriting_slots!(report: report, updates: updates)
        updates
      end

      def ensure_distinct_handwriting_slots!(report:, updates:)
        early_id = updates.key?(:early_handwriting_photo_id) ? updates[:early_handwriting_photo_id] : report.early_handwriting_photo_id
        latest_id = updates.key?(:latest_handwriting_photo_id) ? updates[:latest_handwriting_photo_id] : report.latest_handwriting_photo_id
        return if early_id.blank? || latest_id.blank? || early_id != latest_id

        raise DomainError.new(
          code: "duplicate_handwriting_sample",
          message: "前后对比不能选择同一张书写样本，请分别选择不同日期的样本"
        )
      end

      def resolve_student_handwriting_sample!(student:, photo_id:)
        return nil if photo_id.blank?

        sample = DailyReportPhoto.joins(:daily_report)
          .includes(:daily_report, media_asset: { file_attachment: :blob })
          .where(daily_reports: { student_id: student.id, status: DailyReport::STATUS_SENT })
          .where(is_handwriting_sample: true)
          .find_by(id: photo_id)

        if sample.nil?
          raise DomainError.new(
            code: "invalid_handwriting_sample",
            message: "所选书写样本照片不存在、未标记为书写样本或对应日报尚未确认发送"
          )
        end

        sample
      end

      def growth_fallback_for(failure_kind:, error:)
        case failure_kind
        when :timeout
          [ "timeout", "AI 生成成长总结超过 #{AiGateway.timeout_seconds} 秒超时，已切换降级态，可点击“重试 AI 总结”或“填入标准模板”。" ]
        when :content_safety
          [ "content_safety", "#{error.message}，请改为套用标准成长评语模板或手动编辑后发送。" ]
        else
          [ "error", "AI 服务暂时不可用，已切换降级态，可一键重试或填入标准成长评语模板。" ]
        end
      end

      def reload_report(report_id)
        GrowthReport.with_associations.find(report_id)
      end

      def ensure_not_sent!(report)
        return unless report.sent?

        raise DomainError.new(
          code: "growth_report_already_sent",
          message: "该份成长报告已人工确认发送给家长，不可重复修改或重发"
        )
      end
    end
  end
end
