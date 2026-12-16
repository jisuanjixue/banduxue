module DailyReports
  # Owns grade-band (1-2 vs 3-6) standard fallback comment templates and AI prompt construction
  # so tutors are never blocked when AiGateway times out (>15s) or errors during evening rush hour.
  module GradeBandTemplates
    DEFAULT_ADVICE = "回家后请多肯定学员的专注与进步，早点休息养足精神。"

    module_function

    def standard_template(student:, homework_summary: {}, attendance_record: nil)
      nickname = student.nickname.presence || student.full_name
      band = DailyReport.grade_band_for(student.grade)
      completed = homework_summary[:completed_count].to_i
      total = homework_summary[:total_count].to_i
      duration = homework_summary[:total_duration_minutes].to_i
      progress_text =
        if total.positive?
          "今日完成 #{completed}/#{total} 项作业，累计专注用时 #{duration} 分钟。"
        elsif duration.positive?
          "今日累计专注辅导用时 #{duration} 分钟。"
        else
          "今日已按计划完成晚托期间各项学习安排。"
        end

      arrived_text =
        if attendance_record&.arrived_at.present?
          "#{Display::Formatting.time_hhmm(attendance_record.arrived_at)} 安全到校，"
        else
          ""
        end

      if band == DailyReport::GRADE_BAND_LOWER
        {
          highlight: "#{nickname}#{arrived_text}整体习惯表现稳定，#{progress_text}坐姿与握笔姿势保持良好。",
          detail: "今日重点跟进了书写工整度、口算准确度与自主检查习惯，#{nickname}能够听从引导逐项落实并保持桌面整洁。",
          advice: "回家后可多给予具体表扬（如字迹整洁、主动收拾文具），睡前轻松阅读 10–15 分钟，早点休息。"
        }
      else
        {
          highlight: "#{nickname}#{arrived_text}晚托学习节奏清晰，#{progress_text}各科任务推进井然有序。",
          detail: "分科辅导与错因巩固：针对今日作业中的易错题与薄弱知识点，老师已引导#{nickname}复盘错因并当场订正检查，审题规范度有所提升。",
          advice: "回家后建议请#{nickname}口头复述今天收获最大的一道题目思路，强化独立复查习惯，保证充足睡眠。"
        }
      end
    end

    def build_ai_prompt(report:, student:, homework_summary:, attendance_record:, voice_transcript:, tutor_notes:)
      band = report.grade_band
      focus_guide =
        if band == DailyReport::GRADE_BAND_LOWER
          "低年级（1–2年级）重点关注：坐姿专注习惯、书写工整度、口算与识字阅读习惯，语气亲切鼓励。"
        else
          "中高年级（3–6年级）重点关注：分科作业完成效率、错因诊断与当场订正情况、薄弱知识点巩固，语气专业温和。"
        end

      arrived_label = Display::Formatting.time_hhmm(attendance_record&.arrived_at) || "已到校"
      completed = homework_summary[:completed_count].to_i
      total = homework_summary[:total_count].to_i
      duration = homework_summary[:total_duration_minutes].to_i
      safe_label = Privacy::MinorTextScrubber.safe_ai_student_label(student)
      safe_transcript = Privacy::MinorTextScrubber.scrub_for_ai(voice_transcript.to_s, student: student)
      safe_notes = Privacy::MinorTextScrubber.scrub_for_ai(tutor_notes.to_s, student: student)
      resolved_memory = Memory::LearningMemoryService.prompt_context_for(student, reference_date: report.report_date)

      raw_prompt = <<~PROMPT.strip
        请为小学生晚托学员“#{safe_label}”（#{student.grade}年级，#{DailyReport.grade_band_label(band)}）撰写今日《每日学情日报》草稿。
        #{focus_guide}
        要求：
        1. 将辅导老师原始口语或简短要点自动温和化润色，杜绝生硬批评或焦虑营销话术，聚焦托管陪伴、习惯养成与作业记录。
        2. 严格返回 JSON 对象：{"highlight":"今日亮点与效率点评","detail":"分科辅导与错因/习惯详情","advice":"高情商家庭配合小建议"}。
        今日事实摘要：
        - 到校时间：#{arrived_label}
        - 作业进度：已完成 #{completed}/#{total} 项，总耗时 #{duration} 分钟
        - 老师口语语音转写：#{safe_transcript.presence || '（无语音）'}
        - 老师补充文字要点：#{safe_notes.presence || '（无文字补充）'}
      PROMPT

      combined = resolved_memory.present? ? "#{raw_prompt}\n\n#{resolved_memory}" : raw_prompt
      Privacy::MinorTextScrubber.scrub_for_ai(combined, student: student)
    end
  end
end
