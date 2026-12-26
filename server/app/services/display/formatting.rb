module Display
  # Shared foundational time-zone and actor-name formatting primitives.
  # Keeps domain models and cross-domain modules from reaching into Attendance::DailyState.
  module Formatting
    TIME_ZONE = "Asia/Shanghai"

    module_function

    def end_of_day(date)
      date.in_time_zone(TIME_ZONE).end_of_day
    end

    def time_hhmm(time)
      return nil if time.nil?

      time.in_time_zone(TIME_ZONE).strftime("%H:%M")
    end

    def datetime_ymd_hm(timestamp)
      return nil if timestamp.nil?

      timestamp.in_time_zone(TIME_ZONE).strftime("%Y-%m-%d %H:%M")
    end

    def datetime_md_hm(timestamp)
      return nil if timestamp.nil?

      timestamp.in_time_zone(TIME_ZONE).strftime("%m-%d %H:%M")
    end

    def user_name(user, fallback:)
      return nil if user.nil?

      user.display_name.presence || fallback
    end

    def mask_phone(phone)
      raw = phone.to_s.strip
      return "" if raw.blank? || raw.length < 7

      "#{raw[0, 3]}****#{raw[-4, 4]}"
    end
  end
end
