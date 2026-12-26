module Attendance
  # Thin backwards-compatibility delegate kept for direct callers/tests while
  # all Tutor roster, check-in/out, and leave logic lives inside Attendance::Desk.
  class TutorRosterQuery
    def self.call(user:, access: nil, care_group_id: nil, date: nil, today: Date.current)
      Attendance::Desk.tutor_roster(
        user: user,
        access: access,
        care_group_id: care_group_id,
        date: date,
        today: today
      )
    end
  end
end
