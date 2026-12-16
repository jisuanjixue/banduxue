module GrowthReports
  # Aggregates weekly/monthly Student progress metrics, queries sent Handwriting Samples,
  # auto-pairs baseline vs latest samples, and builds fallback templates.
  module Aggregator
    DEFAULT_ADVICE = "下阶段建议在家继续保持“先复习错题、再计时写作业”的节奏，多肯定学员书写工整与主动订正的细节。"

    module_function

    def resolve_period(period_type:, reference_date: Date.current, period_start_on: nil, period_end_on: nil)
      type = period_type.to_s.strip
      unless GrowthReport::PERIOD_TYPES.include?(type)
        raise DomainError.new(
          code: "invalid_period_type",
          message: "成长报告周期仅支持周度（weekly）或月度（monthly）"
        )
      end

      end_date = period_end_on || reference_date
      window_days = type == GrowthReport::PERIOD_MONTHLY ? 30 : 7
      start_date = period_start_on || (end_date - (window_days - 1).days)
      if end_date < start_date
        raise DomainError.new(code: "invalid_period_range", message: "成长报告统计结束日期不能早于开始日期")
      end

      [ type, start_date, end_date ]
    end

    def aggregate_stats(student:, period_start_on:, period_end_on:)
      start_time = period_start_on.in_time_zone(Display::Formatting::TIME_ZONE).beginning_of_day
      end_time = Display::Formatting.end_of_day(period_end_on)

      attendance_days = student.attendance_records
        .where(attendance_date: period_start_on..period_end_on)
        .where(status: [ Attendance::DailyState::STATUS_ARRIVED, Attendance::DailyState::STATUS_DEPARTED ])
        .count

      daily_totals = daily_homework_durations(student: student, start_date: period_start_on, end_date: period_end_on)
      daily_duration_series = daily_totals.map { |day, mins| { date: day.iso8601, minutes: mins } }
      avg_minutes = daily_totals.any? ? (daily_totals.values.sum / daily_totals.size.to_f).round : 0

      window_days = (period_end_on - period_start_on).to_i + 1
      prev_end = period_start_on - 1.day
      prev_start = prev_end - (window_days - 1).days
      prev_totals = daily_homework_durations(student: student, start_date: prev_start, end_date: prev_end)
      prev_avg = prev_totals.any? ? (prev_totals.values.sum / prev_totals.size.to_f).round : nil
      duration_delta = (prev_avg && avg_minutes.positive?) ? (avg_minutes - prev_avg) : nil

      new_mistakes_count = student.mistake_records
        .parent_visible
        .where(recorded_date: period_start_on..period_end_on)
        .count

      mastered_mistakes_count = student.mistake_records
        .parent_visible
        .where(status: MistakeRecord::STATUS_MASTERED)
        .where(status_updated_at: start_time..end_time)
        .count

      earned_habit_points = student.habit_point_ledgers
        .where(created_at: start_time..end_time)
        .where("points_delta > 0")
        .sum(:points_delta)
        .to_i

      unlocked_badges = student.student_badges
        .where(unlocked_on: period_start_on..period_end_on)
        .ordered
        .map do |sb|
          {
            student_badge_id: sb.id,
            honor_badge_id: sb.honor_badge_id,
            name: sb.badge_name_snapshot,
            icon_key: sb.badge_icon_key_snapshot,
            unlocked_on: sb.unlocked_on.iso8601
          }
        end

      {
        attendance_days: attendance_days,
        avg_daily_duration_minutes: avg_minutes,
        previous_avg_daily_duration_minutes: prev_avg,
        duration_delta_minutes: duration_delta,
        daily_duration_series: daily_duration_series,
        new_mistakes_count: new_mistakes_count,
        mastered_mistakes_count: mastered_mistakes_count,
        earned_habit_points: earned_habit_points,
        unlocked_badges: unlocked_badges
      }
    end

    # Strictly restricts Handwriting Samples to `sent` DailyReports so unsent draft photos
    # can never leak to parents through GrowthReports.
    def sent_handwriting_samples(student:)
      DailyReportPhoto.joins(:daily_report)
        .includes(:daily_report, media_asset: { file_attachment: :blob })
        .where(daily_reports: { student_id: student.id, status: DailyReport::STATUS_SENT })
        .where(is_handwriting_sample: true)
        .order("daily_reports.report_date ASC, daily_report_photos.position ASC, daily_report_photos.id ASC")
        .to_a
    end

    # Auto-pairs earliest baseline sample with the latest sample strictly on or before `period_end_on`
    # (or across all sent samples when `period_end_on` is omitted). Single sample always occupies `latest`.
    def auto_pair_handwriting_samples(samples:, period_end_on: nil)
      eligible = period_end_on ? samples.select { |p| p.daily_report.report_date <= period_end_on } : samples
      return [ nil, nil ] if eligible.empty?
      return [ nil, eligible.first ] if eligible.size == 1

      [ eligible.first, eligible.last ]
    end

    # Single authoritative seam for querying & pairing sent-only Handwriting Samples.
    def pair_sent_handwriting_samples(student:, period_end_on: nil)
      samples = sent_handwriting_samples(student: student)
      auto_pair_handwriting_samples(samples: samples, period_end_on: period_end_on)
    end

    def build_ai_prompt(student:, period_type:, period_start_on:, period_end_on:, stats:)
      period_label = GrowthReport.period_label_for(period_type)
      safe_label = Privacy::MinorTextScrubber.safe_ai_student_label(student)
      resolved_memory = Memory::LearningMemoryService.prompt_context_for(student, reference_date: period_end_on)

      raw_prompt = <<~PROMPT.strip
        你是伴读学小学晚托成长顾问，请为 #{student.grade} 年级学员「#{safe_label}」撰写一份温暖专业、客观鼓励的《#{period_label}》（统计周期：#{period_start_on.iso8601} 至 #{period_end_on.iso8601}）。
        本周期实测数据：
        - 到校晚托天数：#{stats[:attendance_days]} 天
        - 日均作业总耗时：#{stats[:avg_daily_duration_minutes]} 分钟（上一周期均值为 #{stats[:previous_avg_daily_duration_minutes] || '暂无对比'} 分钟）
        - 新增错题记录：#{stats[:new_mistakes_count]} 道；已攻克“巩固已通关”错题：#{stats[:mastered_mistakes_count]} 道
        - 本周期获得正向习惯积分：+#{stats[:earned_habit_points]} 分；新点亮荣誉勋章：#{Array(stats[:unlocked_badges]).size} 枚
        严格返回 JSON 对象：{"summary":"120字以内阶段成长与习惯进步总结","advice":"80字以内下阶段家庭配合暖心建议"}。
        严禁出现学科培训促销、购课或焦虑营销词汇，聚焦习惯养成、作业效率与错题巩固成长档案。
      PROMPT

      combined = resolved_memory.present? ? "#{raw_prompt}\n\n#{resolved_memory}" : raw_prompt
      Privacy::MinorTextScrubber.scrub_for_ai(combined, student: student)
    end

    def standard_template(student:, period_type:, stats:)
      period_word = period_type.to_s == GrowthReport::PERIOD_MONTHLY ? "本月" : "本周"
      attendance = stats[:attendance_days].to_i
      avg_min = stats[:avg_daily_duration_minutes].to_i
      prev_min = stats[:previous_avg_daily_duration_minutes]
      mastered = stats[:mastered_mistakes_count].to_i
      points = stats[:earned_habit_points].to_i

      duration_phrase =
        if prev_min.to_i.positive? && avg_min.positive?
          "日均作业耗时由 #{prev_min} 分钟变化至 #{avg_min} 分钟"
        elsif avg_min.positive?
          "日均作业耗时约 #{avg_min} 分钟"
        else
          "每日按计划推进作业与复习任务"
        end

      {
        summary: "#{period_word}#{student.nickname}共到校晚托 #{attendance} 天，#{duration_phrase}；期间累计攻克并巩固通关错题 #{mastered} 道，收获习惯积分 +#{points} 分，整体专注度与书写规范度稳步提升。",
        advice: DEFAULT_ADVICE
      }
    end

    def daily_homework_durations(student:, start_date:, end_date:)
      student.student_homework_tasks
        .where(homework_date: start_date..end_date, exempt: false)
        .where("duration_minutes > 0")
        .group(:homework_date)
        .sum(:duration_minutes)
        .sort_by { |day, _mins| day }
        .to_h
    end
  end
end
