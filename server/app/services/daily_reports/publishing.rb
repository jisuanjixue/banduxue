module DailyReports
  # Deep domain module owning the complete pre-send DailyReport authoring & publishing lifecycle
  # for Tutors and Managers:
  # - Private photo (1..3) and 10s voice capture with WeChat content safety
  # - Grade-band AI draft execution under a shared 15s hard deadline + ai_fallback & standard template
  # - Strict human-in-the-loop confirm_send! gate (zero parent visibility or push before `sent`)
  class Publishing
    IN_CARE_REQUIRED_MESSAGE = "该学员当前未处于在托状态，暂不可采集或发送新的每日学情日报"

    class << self
      def staff_workspace(access:, student_id:, report_date: Date.current)
        student = access.load_staff_student!(student_id)
        report = DailyReport.with_publishing_associations.find_by(student_id: student.id, report_date: report_date)
        build_staff_payload(student: student, report_date: report_date, report: report)
      end

      def add_photo!(access:, actor:, student_id:, report_date:, uploaded_file:, is_handwriting_sample: false, contains_mistake: false)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)
        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先选择或拍摄学员作业照片")
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        ensure_photo_quota!(report)

        asset = Media::PrivateMediaUploader.call(
          user: actor,
          access: access,
          uploaded_file: uploaded_file,
          category: "homework",
          student_id: student.id
        )

        created_photo = nil
        ActiveRecord::Base.transaction do
          report.lock!
          ensure_not_sent!(report)
          ensure_photo_quota!(report)

          next_pos = (report.daily_report_photos.maximum(:position) || 0) + 1
          created_photo = report.daily_report_photos.create!(
            media_asset: asset,
            is_handwriting_sample: cast_bool(is_handwriting_sample),
            contains_mistake: cast_bool(contains_mistake),
            position: next_pos
          )
          report.update!(operator_user: actor)
        end

        if created_photo&.contains_mistake?
          Mistakes::Extractor.enqueue_from_daily_report_photo!(daily_report_photo: created_photo, actor: actor)
        end

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def update_photo!(access:, actor:, student_id:, photo_id:, is_handwriting_sample: nil, contains_mistake: nil)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        photo = find_student_photo!(student: student, photo_id: photo_id)
        report = photo.daily_report
        ensure_not_sent!(report)

        attrs = {}
        attrs[:is_handwriting_sample] = cast_bool(is_handwriting_sample) unless is_handwriting_sample.nil?
        attrs[:contains_mistake] = cast_bool(contains_mistake) unless contains_mistake.nil?
        photo.update!(attrs) if attrs.any?
        report.update!(operator_user: actor)

        if attrs[:contains_mistake] == true
          Mistakes::Extractor.enqueue_from_daily_report_photo!(daily_report_photo: photo, actor: actor)
        elsif attrs[:contains_mistake] == false
          Mistakes::Book.purge_for_unsent_photo!(photo: photo, ai_only: true)
        end

        build_staff_payload(student: student, report_date: report.report_date, report: reload_report(report.id))
      end

      def remove_photo!(access:, actor:, student_id:, photo_id:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        photo = find_student_photo!(student: student, photo_id: photo_id)
        report = photo.daily_report
        ensure_not_sent!(report)

        ActiveRecord::Base.transaction do
          asset = photo.media_asset
          Mistakes::Book.purge_for_unsent_photo!(photo: photo, ai_only: false)
          photo.destroy!
          report.update!(operator_user: actor)

          # Destroy orphaned private MediaAsset so a deleted unsent draft photo can never be signed later.
          if asset.present? && !DailyReportPhoto.exists?(media_asset_id: asset.id) &&
             !Mistakes::Book.media_asset_referenced?(asset.id)
            asset.destroy!
          end
        end

        build_staff_payload(student: student, report_date: report.report_date, report: reload_report(report.id))
      end

      def attach_voice!(access:, actor:, student_id:, report_date:, uploaded_file:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)
        if uploaded_file.blank?
          raise DomainError.new(code: "missing_file", message: "请先按住录制口语点评语音")
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        asset = Media::PrivateMediaUploader.call(
          user: actor,
          access: access,
          uploaded_file: uploaded_file,
          category: "voice_comment",
          student_id: student.id
        )

        report.update!(voice_media_asset: asset, operator_user: actor)
        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def enqueue_generate!(access:, actor:, student_id:, report_date:, tutor_notes: nil)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        if !tutor_notes.nil? && tutor_notes.to_s.strip.present?
          Security::ContentModerationGuard.verify_text!(content: tutor_notes, user: actor)
        end

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        update_attrs = {
          status: DailyReport::STATUS_AI_GENERATING,
          ai_fallback_reason: nil,
          ai_fallback_message: nil,
          operator_user: actor
        }
        update_attrs[:tutor_notes] = tutor_notes.to_s.strip unless tutor_notes.nil?
        ActiveRecord::Base.transaction do
          report.lock!
          ensure_not_sent!(report)
          report.update!(update_attrs)
        end

        DailyReports::GenerateDraftJob.perform_later(daily_report_id: report.id)

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      # Executes the async grade-band AI draft pipeline via Ai::AsyncTaskRunner.
      # Hard invariants (15s AI-only timeout, post-AI moderation, row-locked CAS commit,
      # zero parent visibility before confirm_send!) are enforced centrally by the runner.
      def execute_ai_draft!(daily_report_id:)
        Ai::AsyncTaskRunner.run(
          model_class: DailyReport,
          record_id: daily_report_id,
          expected_status: DailyReport::STATUS_AI_GENERATING,
          includes: [ :campus, :care_group, :voice_media_asset, :operator_user, { student: [ :campus, :school_class, :bound_parents, { care_group: :lead_tutor_user } ] } ],
          log_tag: "DailyReports::Publishing",
          before_ai: ->(report) {
            unless report.student&.in_care_on?(today: Date.current)
              Ai::AsyncTaskRunner.halt! do |locked, _prep|
                locked.update!(
                  status: DailyReport::STATUS_AI_FALLBACK,
                  ai_fallback_reason: "student_not_in_care",
                  ai_fallback_message: IN_CARE_REQUIRED_MESSAGE.slice(0, 200)
                )
              end
            end

            load_daily_context(student: report.student, report_date: report.report_date)
          },
          ai_call: ->(report, context) {
            student = report.student
            homework_summary = context[:homework_summary]
            transcribed = transcribe_voice_if_present(report: report, student: student)

            prompt = DailyReports::GradeBandTemplates.build_ai_prompt(
              report: report,
              student: student,
              homework_summary: homework_summary,
              attendance_record: context[:attendance_record],
              voice_transcript: transcribed,
              tutor_notes: report.tutor_notes
            )

            ai_result = AiGateway.compose_educational_content(
              task: :daily_report,
              prompt: prompt,
              context: {
                student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student),
                grade: student.grade,
                grade_band: report.grade_band,
                total_duration_minutes: homework_summary[:total_duration_minutes],
                completed_count: homework_summary[:completed_count],
                total_count: homework_summary[:total_count]
              },
              response_format: :json
            )

            { transcript: transcribed, ai_result: ai_result }
          },
          parse_result: ->(_report, raw, _context) {
            data = raw[:ai_result][:data].is_a?(Hash) ? raw[:ai_result][:data] : {}
            highlight = (data[:highlight] || data["highlight"]).to_s.strip
            detail = (data[:detail] || data["detail"]).to_s.strip
            advice = (data[:advice] || data["advice"]).to_s.strip
            if highlight.empty? || detail.empty?
              raise AiGateway::InvalidResponseError, "AI 生成日报结构不完整"
            end

            { transcript: raw[:transcript], highlight: highlight, detail: detail, advice: advice }
          },
          moderate_texts: ->(_report, parsed, _context) {
            [ parsed[:transcript], parsed[:highlight], parsed[:detail], parsed[:advice] ]
          },
          moderation_context: ->(report, _context) {
            {
              user: report.operator_user,
              student: report.student,
              campus_id: report.campus_id,
              allow_deferred_when_no_openid: true
            }
          },
          on_commit: ->(locked, parsed, _extra, context) {
            locked.update!(
              status: DailyReport::STATUS_READY_FOR_REVIEW,
              voice_transcript: parsed[:transcript].presence || locked.voice_transcript,
              ai_highlight: parsed[:highlight].slice(0, 1000),
              ai_detail: parsed[:detail].slice(0, 1500),
              ai_advice: parsed[:advice].presence&.slice(0, 1000) || DailyReports::GradeBandTemplates::DEFAULT_ADVICE,
              ai_fallback_reason: nil,
              ai_fallback_message: nil,
              used_standard_template: false,
              homework_summary_snapshot: context[:homework_summary]
            )
          },
          on_failure: ->(locked, failure_kind, error, context) {
            reason, message = daily_fallback_for(failure_kind: failure_kind, error: error)
            locked.update!(
              status: DailyReport::STATUS_AI_FALLBACK,
              ai_fallback_reason: reason,
              ai_fallback_message: message.to_s.slice(0, 200),
              homework_summary_snapshot: context&.dig(:homework_summary) || locked.homework_summary_snapshot
            )
          }
        )
      end

      def apply_standard_template!(access:, actor:, student_id:, report_date:)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        context = load_daily_context(student: student, report_date: report_date)
        template = DailyReports::GradeBandTemplates.standard_template(
          student: student,
          homework_summary: context[:homework_summary],
          attendance_record: context[:attendance_record]
        )

        ActiveRecord::Base.transaction do
          report.lock!
          ensure_not_sent!(report)
          report.update!(
            status: DailyReport::STATUS_READY_FOR_REVIEW,
            ai_highlight: template[:highlight],
            ai_detail: template[:detail],
            ai_advice: template[:advice],
            used_standard_template: true,
            ai_fallback_reason: nil,
            ai_fallback_message: nil,
            homework_summary_snapshot: context[:homework_summary],
            operator_user: actor
          )
        end

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id), context: context)
      end

      def update_draft!(access:, actor:, student_id:, report_date:, tutor_notes: nil, ai_highlight: nil, ai_detail: nil, ai_advice: nil, habit_rule_ids: nil)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE)

        Security::ContentModerationGuard.verify_texts!(
          values: [ tutor_notes, ai_highlight, ai_detail, ai_advice ],
          user: actor,
          student: student,
          campus_id: student.campus_id
        )

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        attrs = { operator_user: actor }
        attrs[:tutor_notes] = tutor_notes.to_s.strip unless tutor_notes.nil?
        attrs[:ai_highlight] = ai_highlight.to_s.strip unless ai_highlight.nil?
        attrs[:ai_detail] = ai_detail.to_s.strip unless ai_detail.nil?
        attrs[:ai_advice] = ai_advice.to_s.strip unless ai_advice.nil?
        unless habit_rule_ids.nil?
          validated_rules = Incentives::HabitPointsService.normalize_and_validate_rules!(
            campus: student.campus,
            raw_ids: habit_rule_ids
          )
          attrs[:selected_habit_rule_ids] = validated_rules.map(&:id)
        end

        ActiveRecord::Base.transaction do
          report.lock!
          ensure_not_sent!(report)

          effective_highlight = attrs.key?(:ai_highlight) ? attrs[:ai_highlight] : report.ai_highlight.to_s.strip
          effective_detail = attrs.key?(:ai_detail) ? attrs[:ai_detail] : report.ai_detail.to_s.strip
          if [ DailyReport::STATUS_COLLECTING, DailyReport::STATUS_AI_FALLBACK, DailyReport::STATUS_AI_GENERATING ].include?(report.status) &&
             effective_highlight.present? && effective_detail.present?
            attrs[:status] = DailyReport::STATUS_READY_FOR_REVIEW
            attrs[:ai_fallback_reason] = nil
            attrs[:ai_fallback_message] = nil
          end

          report.update!(attrs)
        end

        build_staff_payload(student: student, report_date: report_date, report: reload_report(report.id))
      end

      def confirm_send!(access:, actor:, student_id:, report_date:, ai_highlight: nil, ai_detail: nil, ai_advice: nil, habit_rule_ids: nil, guide_card_mistake_ids: nil, guide_card_edits: nil)
        student = access.load_staff_student!(student_id, require_in_care: true, in_care_message: IN_CARE_REQUIRED_MESSAGE, today: Date.current)

        report = find_or_create_editable_report!(student: student, report_date: report_date, actor: actor)
        candidate_highlight = (ai_highlight.nil? ? report.ai_highlight : ai_highlight).to_s.strip
        candidate_detail = (ai_detail.nil? ? report.ai_detail : ai_detail).to_s.strip
        candidate_advice = (ai_advice.nil? ? report.ai_advice : ai_advice).to_s.strip

        if candidate_highlight.present? || candidate_detail.present? || candidate_advice.present?
          Security::ContentModerationGuard.verify_texts!(
            values: [ candidate_highlight, candidate_detail, candidate_advice ],
            user: actor,
            student: student,
            campus_id: student.campus_id
          )
        end

        prepared_guide_edits = Mistakes::SocraticGuideService.prepare_bundled_edits!(
          student: student,
          actor: actor,
          raw_edits: guide_card_edits
        )

        context = load_daily_context(student: student, report_date: report_date)
        habit_award = nil
        published_guide_cards = []
        now = Time.current

        ActiveRecord::Base.transaction do
          student.lock!
          report.lock!
          ensure_not_sent!(report)

          final_highlight = (ai_highlight.nil? ? report.ai_highlight : ai_highlight).to_s.strip
          final_detail = (ai_detail.nil? ? report.ai_detail : ai_detail).to_s.strip
          final_advice = (ai_advice.nil? ? report.ai_advice : ai_advice).to_s.strip

          if final_highlight.empty? || final_detail.empty?
            raise DomainError.new(
              code: "incomplete_report_content",
              message: "发送前请先完善“今日亮点”与“辅导详情”（可点击 AI 生成或填入标准评语模板）"
            )
          end

          if final_highlight != candidate_highlight || final_detail != candidate_detail || final_advice != candidate_advice
            Security::ContentModerationGuard.verify_texts!(
              values: [ final_highlight, final_detail, final_advice ],
              user: actor,
              student: student,
              campus_id: student.campus_id
            )
          end

          effective_rule_ids = habit_rule_ids.nil? ? report.selected_habit_rule_ids : habit_rule_ids
          validated_rules = Incentives::HabitPointsService.normalize_and_validate_rules!(
            campus: student.campus,
            raw_ids: effective_rule_ids
          )

          report.update!(
            status: DailyReport::STATUS_SENT,
            ai_highlight: final_highlight,
            ai_detail: final_detail,
            ai_advice: final_advice.presence || DailyReports::GradeBandTemplates::DEFAULT_ADVICE,
            ai_fallback_reason: nil,
            ai_fallback_message: nil,
            selected_habit_rule_ids: validated_rules.map(&:id),
            homework_summary_snapshot: context[:homework_summary],
            operator_user: actor,
            sent_by_user: actor,
            sent_at: now
          )

          habit_award = Incentives::HabitPointsService.award_for_daily_report!(
            student: student,
            daily_report: report,
            rules: validated_rules,
            actor: actor
          )

          target_guide_mistake_ids = resolve_bundled_guide_mistake_ids!(
            student: student,
            report: report,
            report_date: report_date,
            raw_ids: guide_card_mistake_ids,
            prepared_edits: prepared_guide_edits
          )
          published_guide_cards = Mistakes::SocraticGuideService.publish_bundled_in_transaction!(
            student: student,
            mistake_ids: target_guide_mistake_ids,
            actor: actor,
            published_via: MistakeGuideCard::PUBLISHED_VIA_DAILY_REPORT,
            prepared_edits: prepared_guide_edits,
            now: now
          )
        end

        DailyReports::SendNotificationJob.perform_later(daily_report_id: report.id)

        build_staff_payload(
          student: student.reload,
          report_date: report_date,
          report: reload_report(report.id),
          context: context,
          habit_award: habit_award,
          published_guide_card_count: published_guide_cards.size
        )
      end

      private

      def ensure_not_sent!(report)
        return unless report.sent?

        raise DomainError.new(
          code: "report_already_sent",
          message: "该份每日学情日报已人工确认发送给家长，不可重复修改或重发"
        )
      end

      def ensure_photo_quota!(report)
        return if report.daily_report_photos.count < DailyReport::MAX_PHOTOS

        raise DomainError.new(
          code: "max_photos_exceeded",
          message: "每份每日学情日报最多上传 #{DailyReport::MAX_PHOTOS} 张作业照片"
        )
      end

      def find_student_photo!(student:, photo_id:)
        DailyReportPhoto.joins(:daily_report)
          .where(daily_reports: { student_id: student.id })
          .find(photo_id)
      end

      def reload_report(report_id)
        DailyReport.with_publishing_associations.find(report_id)
      end

      def find_or_create_editable_report!(student:, report_date:, actor:)
        report =
          begin
            ActiveRecord::Base.transaction(requires_new: true) do
              DailyReport.find_or_create_by!(student: student, report_date: report_date) do |record|
                record.campus_id = student.campus_id
                record.care_group_id = student.care_group_id
                record.grade_band = DailyReport.grade_band_for(student.grade)
                record.status = DailyReport::STATUS_COLLECTING
                record.operator_user = actor
              end
            end
          rescue ActiveRecord::RecordNotUnique
            DailyReport.find_by!(student: student, report_date: report_date)
          end

        ensure_not_sent!(report)
        report
      end

      def load_daily_context(student:, report_date:)
        homework_summary = Homework::StudentTaskManager.daily_summary(
          student: student,
          homework_date: report_date
        )
        attendance_record = AttendanceRecord.find_by(student_id: student.id, attendance_date: report_date)
        active_leave = LeaveRequest.active.find_by(student_id: student.id, attendance_date: report_date)
        daily_state = Attendance::DailyState.new(
          student: student,
          date: report_date,
          today: Date.current,
          attendance_record: attendance_record,
          active_leave: active_leave
        )

        {
          homework_summary: homework_summary,
          attendance_record: attendance_record,
          daily_state: daily_state
        }
      end

      def resolve_bundled_guide_mistake_ids!(student:, report:, report_date:, raw_ids:, prepared_edits:)
        default_ids = Mistakes::SocraticGuideService
          .bundled_guide_cards_for_daily_report(student: student, report: report, report_date: report_date)
          .map { |item| item[:mistake_id].to_i }

        if raw_ids.nil?
          return (default_ids + prepared_edits.keys).uniq
        end

        explicit_ids = Array(raw_ids).map(&:to_i).select(&:positive?).uniq
        if explicit_ids.any?
          owned_count = student.mistake_records.where(id: explicit_ids).count
          if owned_count != explicit_ids.size
            raise DomainError.new(
              code: "invalid_mistake_selection",
              message: "打包放行包含不属于当前学员的错题记录"
            )
          end
        end
        (explicit_ids + prepared_edits.keys).uniq
      end

      def build_staff_payload(student:, report_date:, report:, context: nil, habit_award: nil, published_guide_card_count: nil)
        ctx = context || load_daily_context(student: student, report_date: report_date)
        daily_state = ctx[:daily_state]
        attendance_record = ctx[:attendance_record]

        payload = {
          report_date: report_date.iso8601,
          student: DailyReports::Serializers.student_brief(student),
          attendance_summary: {
            status: daily_state.status,
            status_label: daily_state.status_label,
            arrived_time_label: Display::Formatting.time_hhmm(attendance_record&.arrived_at),
            departed_time_label: Display::Formatting.time_hhmm(attendance_record&.departed_at)
          },
          homework_summary: ctx[:homework_summary],
          available_habit_rules: student.campus.habit_point_rules.active.ordered.map { |r| Incentives::Serializers.habit_rule(r) },
          daily_report: DailyReports::Serializers.staff_report(
            report: report,
            student: student,
            report_date: report_date
          ),
          bundled_guide_cards: Mistakes::SocraticGuideService.bundled_guide_cards_for_daily_report(
            student: student,
            report: report,
            report_date: report_date
          ),
          share_card: report&.sent? ? DailyReports::Serializers.share_card(student: student, report: report) : nil
        }
        payload[:habit_award] = habit_award unless habit_award.nil?
        payload[:published_guide_card_count] = published_guide_card_count unless published_guide_card_count.nil?
        payload
      end

      def transcribe_voice_if_present(report:, student:)
        asset = report.voice_media_asset
        return nil unless asset&.file&.attached?

        audio_bytes = asset.file.download
        result = AiGateway.transcribe_voice(
          audio_bytes: audio_bytes,
          filename: asset.file.filename.to_s,
          content_type: asset.file.content_type.presence || "audio/mpeg",
          context: { student_nickname: Privacy::MinorTextScrubber.safe_ai_student_label(student), grade: student.grade }
        )
        result[:text].to_s.strip
      end

      def daily_fallback_for(failure_kind:, error:)
        case failure_kind
        when :timeout
          [ "timeout", "AI 生成日报超过 #{AiGateway.timeout_seconds} 秒超时，已自动进入降级待手动确认，可点击“重试 AI 生成”或“填入本学段标准评语模板”。" ]
        when :content_safety
          [ "content_safety", "#{error.message}，请改为手动微调评语或填入标准模板后发送。" ]
        else
          [ "error", "AI 服务暂时不可用，已切换降级待手动确认，可重试 AI 或一键填入本学段标准评语模板。" ]
        end
      end

      def cast_bool(val)
        ActiveModel::Type::Boolean.new.cast(val) == true
      end
    end
  end
end
