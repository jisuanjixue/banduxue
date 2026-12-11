require "test_helper"

module GrowthReports
  class HandwritingPairingTest < ActiveSupport::TestCase
    VALID_PNG = WechatGateway::FakeAdapter::MINIMAL_PNG_BYTES

    test "pairs sent-only handwriting samples ordered by date and position, placing a single sample into latest" do
      tutor = User.create!(phone_number: "13800149101", display_name: "陈老师")
      tutor.user_roles.create!(role: User::TUTOR, active: true)
      campus = Campus.create!(name: "书写配对测试校区")
      school_class = SchoolClass.create!(campus: campus, school_name: "实验小学", grade: 3, class_number: 1)
      group = CareGroup.create!(campus: campus, name: "三四年级晚托组")
      student = Student.create!(
        campus: campus,
        school_class: school_class,
        care_group: group,
        full_name: "林子墨",
        nickname: "子墨",
        grade: 3,
        care_expires_on: Date.current + 30.days,
        lifecycle_status: Student::IN_CARE
      )

      # Unsent draft handwriting photo + sent non-handwriting photo MUST be ignored
      draft_report = DailyReport.create!(
        student: student,
        campus: campus,
        care_group: group,
        operator_user: tutor,
        grade_band: DailyReport::GRADE_BAND_LOWER,
        report_date: Date.current - 10.days,
        status: DailyReport::STATUS_READY_FOR_REVIEW
      )
      draft_photo = attach_report_photo!(report: draft_report, tutor: tutor, student: student, position: 1, handwriting: true, filename: "draft_hw.png")

      day1_report = DailyReport.create!(
        student: student,
        campus: campus,
        care_group: group,
        operator_user: tutor,
        sent_by_user: tutor,
        grade_band: DailyReport::GRADE_BAND_LOWER,
        report_date: Date.current - 5.days,
        status: DailyReport::STATUS_SENT,
        sent_at: 5.days.ago
      )
      attach_report_photo!(report: day1_report, tutor: tutor, student: student, position: 0, handwriting: false, filename: "general.png")

      # 0 sent handwriting samples -> [nil, nil]
      assert_equal [ nil, nil ], GrowthReports::Aggregator.pair_sent_handwriting_samples(student: student)

      # 1 sent handwriting sample -> [nil, latest] (never early)
      first_pos2 = attach_report_photo!(report: day1_report, tutor: tutor, student: student, position: 2, handwriting: true, filename: "hw_day1_pos2.png")
      early, latest = GrowthReports::Aggregator.pair_sent_handwriting_samples(student: student)
      assert_nil early
      assert_equal first_pos2.id, latest.id

      # Add an earlier position (position: 1) on the SAME report_date -> must sort before position: 2
      first_pos1 = attach_report_photo!(report: day1_report, tutor: tutor, student: student, position: 1, handwriting: true, filename: "hw_day1_pos1.png")
      early, latest = GrowthReports::Aggregator.pair_sent_handwriting_samples(student: student)
      assert_equal first_pos1.id, early.id
      assert_equal first_pos2.id, latest.id

      # Add a later sent report date -> earliest stays pos1, latest becomes day2; period_end_on cutoff respected
      day2_report = DailyReport.create!(
        student: student,
        campus: campus,
        care_group: group,
        operator_user: tutor,
        sent_by_user: tutor,
        grade_band: DailyReport::GRADE_BAND_LOWER,
        report_date: Date.current - 1.day,
        status: DailyReport::STATUS_SENT,
        sent_at: 1.day.ago
      )
      day2_hw = attach_report_photo!(report: day2_report, tutor: tutor, student: student, position: 1, handwriting: true, filename: "hw_day2.png")

      early, latest = GrowthReports::Aggregator.pair_sent_handwriting_samples(student: student)
      assert_equal first_pos1.id, early.id
      assert_equal day2_hw.id, latest.id
      assert_not_equal draft_photo.id, early.id

      cutoff_early, cutoff_latest = GrowthReports::Aggregator.pair_sent_handwriting_samples(
        student: student,
        period_end_on: Date.current - 3.days
      )
      assert_equal first_pos1.id, cutoff_early.id
      assert_equal first_pos2.id, cutoff_latest.id
    end

    private

    def attach_report_photo!(report:, tutor:, student:, position:, handwriting:, filename:)
      asset = Media::PrivateMediaUploader.store_generated!(
        owner_user: tutor,
        student: student,
        campus_id: student.campus_id,
        category: "handwriting_sample",
        bytes: VALID_PNG,
        filename: filename,
        content_type: "image/png"
      )
      report.daily_report_photos.create!(
        media_asset: asset,
        position: position,
        is_handwriting_sample: handwriting
      )
    end
  end
end
