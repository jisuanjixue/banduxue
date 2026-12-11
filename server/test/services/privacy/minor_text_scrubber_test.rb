require "test_helper"

module Privacy
  class MinorTextScrubberTest < ActiveSupport::TestCase
    FakeSchoolClass = Struct.new(:school_name, :grade, :class_number, :display_name, keyword_init: true)
    FakeStudent = Struct.new(:full_name, :nickname, :school_class, keyword_init: true)

    test "replaces legal full name with nickname and scrubs day school plus all Chinese and numeric class spellings" do
      school_class = FakeSchoolClass.new(
        school_name: "实验小学",
        grade: 3,
        class_number: 2,
        display_name: "实验小学三(2)班"
      )
      student = FakeStudent.new(full_name: "陈乐乐", nickname: "乐乐", school_class: school_class)

      variants = [
        "陈乐乐在实验小学三年级2班听写全对",
        "陈乐乐在实验小学三(2)班数学全对",
        "陈乐乐在三年级2班书写很工整",
        "陈乐乐在三(2)班订正很快",
        "陈乐乐在三（2）班专注力提升",
        "陈乐乐在3年级2班表现优秀",
        "陈乐乐在3(2)班坚持打卡",
        "陈乐乐在3（2）班按时交作业",
        "陈乐乐在3-2班字迹工整",
        "陈乐乐在3.2班进步显著",
        "陈乐乐在实验小学参加朗诵"
      ]

      variants.each do |raw|
        scrubbed = Privacy::MinorTextScrubber.scrub(raw, student: student)
        assert_includes scrubbed, "乐乐", "expected nickname in: #{scrubbed}"
        assert_not_includes scrubbed, "陈乐乐", "leaked full name in: #{scrubbed}"
        assert_not_includes scrubbed, "实验小学", "leaked school name in: #{scrubbed}"
        assert_not_includes scrubbed, "2班", "leaked class identifier in: #{scrubbed}"
        assert_includes scrubbed, "校内"
        assert_not_includes scrubbed, "校内校内"
      end
    end

    test "collapses adjacent school placeholders and enforces max_length truncation" do
      school_class = FakeSchoolClass.new(
        school_name: "育才小学",
        grade: 4,
        class_number: 5,
        display_name: "育才小学四年5班"
      )
      student = FakeStudent.new(full_name: "林小宇", nickname: "小宇", school_class: school_class)

      raw = "林小宇今天在育才小学四年级5班完成作业后，#{"认真检查并工整订正错题，" * 8}"
      scrubbed = Privacy::MinorTextScrubber.scrub(raw, student: student)

      assert_operator scrubbed.length, :<=, 72
      assert_not_includes scrubbed, "林小宇"
      assert_not_includes scrubbed, "育才小学"
      assert_not_includes scrubbed, "校内校内"

      unbounded = Privacy::MinorTextScrubber.scrub(raw, student: student, max_length: nil)
      assert_operator unbounded.length, :>, 72
    end

    test "handles blank text, missing school_class, and blank nickname safely" do
      student_no_class = FakeStudent.new(full_name: "周明远", nickname: "", school_class: nil)

      assert_equal "", Privacy::MinorTextScrubber.scrub("   ", student: student_no_class)
      assert_equal "", Privacy::MinorTextScrubber.scrub(nil, student: student_no_class)
      assert_equal "同学今天按时完成听写", Privacy::MinorTextScrubber.scrub("周明远今天按时完成听写", student: student_no_class)
    end
  end
end
