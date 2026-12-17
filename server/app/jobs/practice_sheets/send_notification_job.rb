module PracticeSheets
  # Asynchronous Service Account template notification job triggered EXCLUSIVELY after
  # a Tutor or Manager explicitly confirms and publishes a PracticeSheet (bundled with
  # any linked Socratic Guide Cards in one consolidated push).
  class SendNotificationJob < ApplicationJob
    queue_as :default

    DEFAULT_TEMPLATE_ID = "banduxue_practice_sheet_notice"

    def perform(practice_sheet_id:)
      sheet = PracticeSheet.includes(:campus, :published_by_user, student: :bound_parents)
        .find_by(id: practice_sheet_id)
      return if sheet.nil? || !sheet.ready? || !sheet.published?

      student = sheet.student
      publisher_name = Display::Formatting.user_name(sheet.published_by_user, fallback: "辅导老师") || "辅导老师"

      data = {
        student_name: student.nickname,
        date: sheet.practice_date.iso8601,
        campus: sheet.campus.name,
        publisher: publisher_name,
        title: sheet.title.to_s.slice(0, 40),
        remark: "专属巩固练习卷与防剧透启发式讲题卡已确认放行，请查看错题档案"
      }

      page = Notifications::WechatNotifier.workspace_path(
        tab: "mistakes",
        student_id: student.id
      )
      Notifications::WechatNotifier.deliver!(
        to: student,
        template_env_key: "WECHAT_TEMPLATE_PRACTICE_SHEET",
        default_template_id: DEFAULT_TEMPLATE_ID,
        data: data,
        page: page,
        context_label: "practice_sheet_id=#{sheet.id}"
      )
    end
  end
end
