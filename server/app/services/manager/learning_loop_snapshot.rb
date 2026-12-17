module Manager
  # Deep single-pass PostgreSQL read module computing BOTH multi-campus `campus_comparisons`
  # and scoped `learning_loop_metrics` (for Brand Owner, campus-scoped Manager, or CareGroup)
  # in strictly 3 SQL queries using `COUNT(*) FILTER (WHERE ...)` (ADR-0008 & ADR-0009).
  class LearningLoopSnapshot
    ALLOWED_PERIOD_DAYS = [ 7, 14, 30 ].freeze
    DEFAULT_PERIOD_DAYS = 7
    TERMINAL_CARD_STATUSES = [
      MistakeGuideCard::STATUS_DRAFT,
      MistakeGuideCard::STATUS_AI_FALLBACK,
      MistakeGuideCard::STATUS_PUBLISHED
    ].freeze

    Result = Data.define(:period_days, :learning_loop_metrics, :campus_comparisons)

    class << self
      def normalize_period_days!(raw_days)
        return DEFAULT_PERIOD_DAYS if raw_days.blank?

        days = Integer(raw_days.to_s.strip, 10)
        return days if ALLOWED_PERIOD_DAYS.include?(days)

        raise DomainError.new(
          code: "invalid_period_days",
          message: "统计周期仅支持 7、14 或 30 天"
        )
      rescue ArgumentError, TypeError
        raise DomainError.new(
          code: "invalid_period_days",
          message: "统计周期仅支持 7、14 或 30 天"
        )
      end

      def fetch(campuses:, scoped_campus_ids:, target_date:, period_days: nil, care_group_id: nil)
        days = normalize_period_days!(period_days)
        campus_list = Array(campuses)
        all_campus_ids = campus_list.map(&:id)
        scoped_ids = Array(scoped_campus_ids).map(&:to_i).uniq

        if (scoped_ids - all_campus_ids).any?
          raise ArgumentError, "scoped_campus_ids 必须属于已授权校区集合"
        end

        period_end_date = target_date
        period_start_date = target_date - (days - 1).days
        period_start_time = period_start_date.in_time_zone(Display::Formatting::TIME_ZONE).beginning_of_day
        period_end_time = period_end_date.in_time_zone(Display::Formatting::TIME_ZONE).end_of_day
        group_id = care_group_id.present? ? care_group_id.to_i : nil

        if all_campus_ids.empty?
          empty_metrics = format_counts.merge(
            period_days: days,
            period_start_date: period_start_date.iso8601,
            period_end_date: period_end_date.iso8601
          )
          return Result.new(period_days: days, learning_loop_metrics: empty_metrics, campus_comparisons: [])
        end

        event_counts = fetch_review_event_counts(
          campus_ids: all_campus_ids,
          start_time: period_start_time,
          end_time: period_end_time,
          care_group_id: group_id
        )
        queue_counts = fetch_active_queue_counts(
          campus_ids: all_campus_ids,
          target_date: target_date,
          care_group_id: group_id
        )
        card_counts = fetch_guide_card_counts(
          campus_ids: all_campus_ids,
          start_time: period_start_time,
          end_time: period_end_time,
          care_group_id: group_id
        )

        # Build both unfiltered campus comparisons and scoped (optional CareGroup) totals from one scan.
        campus_rows = {}
        scoped_rows = []
        all_campus_ids.each do |cid|
          ev = event_counts.fetch(cid, {})
          qu = queue_counts.fetch(cid, {})
          cd = card_counts.fetch(cid, {})

          campus_rows[cid] = format_counts(
            completed: ev[:completed].to_i,
            overdue: qu[:overdue].to_i,
            due_today: qu[:due_today].to_i,
            stage3_attempts: ev[:stage3_attempts].to_i,
            graduated_21d: ev[:graduated_21d].to_i,
            card_total: cd[:card_total].to_i,
            card_fallback: cd[:card_fallback].to_i,
            card_timeout: cd[:card_timeout].to_i,
            card_cache_hit: cd[:card_cache_hit].to_i
          )

          next unless scoped_ids.include?(cid)

          scoped_rows << if group_id
            {
              completed: ev[:group_completed].to_i,
              overdue: qu[:group_overdue].to_i,
              due_today: qu[:group_due_today].to_i,
              stage3_attempts: ev[:group_stage3_attempts].to_i,
              graduated_21d: ev[:group_graduated_21d].to_i,
              card_total: cd[:group_card_total].to_i,
              card_fallback: cd[:group_card_fallback].to_i,
              card_timeout: cd[:group_card_timeout].to_i,
              card_cache_hit: cd[:group_card_cache_hit].to_i
            }
          else
            {
              completed: ev[:completed].to_i,
              overdue: qu[:overdue].to_i,
              due_today: qu[:due_today].to_i,
              stage3_attempts: ev[:stage3_attempts].to_i,
              graduated_21d: ev[:graduated_21d].to_i,
              card_total: cd[:card_total].to_i,
              card_fallback: cd[:card_fallback].to_i,
              card_timeout: cd[:card_timeout].to_i,
              card_cache_hit: cd[:card_cache_hit].to_i
            }
          end
        end

        metrics = format_counts(
          completed: scoped_rows.sum { |r| r[:completed] },
          overdue: scoped_rows.sum { |r| r[:overdue] },
          due_today: scoped_rows.sum { |r| r[:due_today] },
          stage3_attempts: scoped_rows.sum { |r| r[:stage3_attempts] },
          graduated_21d: scoped_rows.sum { |r| r[:graduated_21d] },
          card_total: scoped_rows.sum { |r| r[:card_total] },
          card_fallback: scoped_rows.sum { |r| r[:card_fallback] },
          card_timeout: scoped_rows.sum { |r| r[:card_timeout] },
          card_cache_hit: scoped_rows.sum { |r| r[:card_cache_hit] }
        ).merge(
          period_days: days,
          period_start_date: period_start_date.iso8601,
          period_end_date: period_end_date.iso8601
        )

        comparisons = campus_list.map do |campus|
          campus_rows.fetch(campus.id).merge(campus_id: campus.id, campus_name: campus.name)
        end.sort_by do |row|
          [ -row[:overdue_backlog_count], row[:review_on_time_rate_percent], row[:campus_id] ]
        end

        Result.new(
          period_days: days,
          learning_loop_metrics: metrics,
          campus_comparisons: comparisons
        )
      end

      private

      def fetch_review_event_counts(campus_ids:, start_time:, end_time:, care_group_id:)
        scope = MistakeReviewEvent
          .where(campus_id: campus_ids, recorded_at: start_time..end_time)
        scope = scope.left_outer_joins(:student) if care_group_id

        select_parts = [
          "mistake_review_events.campus_id AS agg_campus_id",
          "COUNT(*) AS completed_cnt",
          sanitize_sql("COUNT(*) FILTER (WHERE mistake_review_events.stage_before = ?) AS stage3_cnt", MistakeRecord::REVIEW_STAGE_DAY_21),
          sanitize_sql(
            "COUNT(*) FILTER (WHERE mistake_review_events.stage_before = ? AND mistake_review_events.stage_after = ? AND mistake_review_events.outcome = ?) AS grad_21d_cnt",
            MistakeRecord::REVIEW_STAGE_DAY_21,
            MistakeRecord::REVIEW_STAGE_MASTERED,
            MistakeReviewEvent::OUTCOME_PASSED
          )
        ]

        if care_group_id
          select_parts << sanitize_sql("COUNT(*) FILTER (WHERE students.care_group_id = ?) AS grp_completed_cnt", care_group_id)
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_review_events.stage_before = ?) AS grp_stage3_cnt",
            care_group_id,
            MistakeRecord::REVIEW_STAGE_DAY_21
          )
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_review_events.stage_before = ? AND mistake_review_events.stage_after = ? AND mistake_review_events.outcome = ?) AS grp_grad_21d_cnt",
            care_group_id,
            MistakeRecord::REVIEW_STAGE_DAY_21,
            MistakeRecord::REVIEW_STAGE_MASTERED,
            MistakeReviewEvent::OUTCOME_PASSED
          )
        end

        rows = scope.group("mistake_review_events.campus_id").select(Arel.sql(select_parts.join(", ")))
        rows.each_with_object({}) do |row, map|
          map[row.agg_campus_id.to_i] = {
            completed: row.completed_cnt.to_i,
            stage3_attempts: row.stage3_cnt.to_i,
            graduated_21d: row.grad_21d_cnt.to_i,
            group_completed: care_group_id ? row.grp_completed_cnt.to_i : 0,
            group_stage3_attempts: care_group_id ? row.grp_stage3_cnt.to_i : 0,
            group_graduated_21d: care_group_id ? row.grp_grad_21d_cnt.to_i : 0
          }
        end
      end

      def fetch_active_queue_counts(campus_ids:, target_date:, care_group_id:)
        scope = MistakeRecord
          .joins(:student)
          .merge(Student.in_care(today: target_date))
          .active_in_review_queue
          .where(campus_id: campus_ids)

        select_parts = [
          "mistake_records.campus_id AS agg_campus_id",
          sanitize_sql("COUNT(*) FILTER (WHERE mistake_records.next_review_on < ?) AS overdue_cnt", target_date),
          sanitize_sql("COUNT(*) FILTER (WHERE mistake_records.next_review_on = ?) AS due_today_cnt", target_date)
        ]

        if care_group_id
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_records.next_review_on < ?) AS grp_overdue_cnt",
            care_group_id,
            target_date
          )
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_records.next_review_on = ?) AS grp_due_today_cnt",
            care_group_id,
            target_date
          )
        end

        rows = scope.group("mistake_records.campus_id").select(Arel.sql(select_parts.join(", ")))
        rows.each_with_object({}) do |row, map|
          map[row.agg_campus_id.to_i] = {
            overdue: row.overdue_cnt.to_i,
            due_today: row.due_today_cnt.to_i,
            group_overdue: care_group_id ? row.grp_overdue_cnt.to_i : 0,
            group_due_today: care_group_id ? row.grp_due_today_cnt.to_i : 0
          }
        end
      end

      def fetch_guide_card_counts(campus_ids:, start_time:, end_time:, care_group_id:)
        scope = MistakeGuideCard
          .where(campus_id: campus_ids, status: TERMINAL_CARD_STATUSES)
          .where("COALESCE(mistake_guide_cards.generated_at, mistake_guide_cards.created_at) BETWEEN ? AND ?", start_time, end_time)
        scope = scope.left_outer_joins(:student) if care_group_id

        select_parts = [
          "mistake_guide_cards.campus_id AS agg_campus_id",
          "COUNT(*) AS card_total_cnt",
          sanitize_sql(
            "COUNT(*) FILTER (WHERE mistake_guide_cards.status = ? OR mistake_guide_cards.fallback_reason IS NOT NULL) AS card_fallback_cnt",
            MistakeGuideCard::STATUS_AI_FALLBACK
          ),
          sanitize_sql(
            "COUNT(*) FILTER (WHERE mistake_guide_cards.fallback_reason = ?) AS card_timeout_cnt",
            MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT
          ),
          "COUNT(*) FILTER (WHERE mistake_guide_cards.cache_hit IS TRUE) AS card_cache_hit_cnt"
        ]

        if care_group_id
          select_parts << sanitize_sql("COUNT(*) FILTER (WHERE students.care_group_id = ?) AS grp_card_total_cnt", care_group_id)
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND (mistake_guide_cards.status = ? OR mistake_guide_cards.fallback_reason IS NOT NULL)) AS grp_card_fallback_cnt",
            care_group_id,
            MistakeGuideCard::STATUS_AI_FALLBACK
          )
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_guide_cards.fallback_reason = ?) AS grp_card_timeout_cnt",
            care_group_id,
            MistakeGuideCard::FALLBACK_REASON_AI_TIMEOUT
          )
          select_parts << sanitize_sql(
            "COUNT(*) FILTER (WHERE students.care_group_id = ? AND mistake_guide_cards.cache_hit IS TRUE) AS grp_card_cache_hit_cnt",
            care_group_id
          )
        end

        rows = scope.group("mistake_guide_cards.campus_id").select(Arel.sql(select_parts.join(", ")))
        rows.each_with_object({}) do |row, map|
          map[row.agg_campus_id.to_i] = {
            card_total: row.card_total_cnt.to_i,
            card_fallback: row.card_fallback_cnt.to_i,
            card_timeout: row.card_timeout_cnt.to_i,
            card_cache_hit: row.card_cache_hit_cnt.to_i,
            group_card_total: care_group_id ? row.grp_card_total_cnt.to_i : 0,
            group_card_fallback: care_group_id ? row.grp_card_fallback_cnt.to_i : 0,
            group_card_timeout: care_group_id ? row.grp_card_timeout_cnt.to_i : 0,
            group_card_cache_hit: care_group_id ? row.grp_card_cache_hit_cnt.to_i : 0
          }
        end
      end

      def sanitize_sql(sql, *binds)
        ActiveRecord::Base.sanitize_sql_array([ sql, *binds ])
      end

      def format_counts(
        completed: 0,
        overdue: 0,
        due_today: 0,
        stage3_attempts: 0,
        graduated_21d: 0,
        card_total: 0,
        card_fallback: 0,
        card_timeout: 0,
        card_cache_hit: 0
      )
        {
          completed_review_events_count: completed,
          overdue_backlog_count: overdue,
          due_today_count: due_today,
          review_on_time_rate_percent: percent(completed, completed + overdue),
          stage_3_review_attempts_count: stage3_attempts,
          graduated_21d_count: graduated_21d,
          mastery_graduation_rate_percent: percent(graduated_21d, stage3_attempts),
          guide_card_total_count: card_total,
          guide_card_fallback_count: card_fallback,
          guide_card_fallback_rate_percent: percent(card_fallback, card_total),
          guide_card_timeout_fallback_count: card_timeout,
          guide_card_timeout_fallback_rate_percent: percent(card_timeout, card_total),
          guide_card_cache_hit_count: card_cache_hit,
          guide_card_cache_hit_rate_percent: percent(card_cache_hit, card_total)
        }
      end

      def percent(numerator, denominator)
        return 0 if denominator <= 0

        ((numerator * 100.0) / denominator).round
      end
    end
  end
end
