module Acquisition
  # Solid Queue adapter delivering asynchronous WeChat Service Account notifications
  # for TrialPass booking (to Brand Owners + target Campus Managers) and referral
  # conversion rewards (to referrer Parent).
  class SendTrialPassNotificationJob < ApplicationJob
    queue_as :default

    KIND_BOOKING = "booking"
    KIND_CONVERSION = "conversion"

    def perform(trial_pass_id:, kind:)
      pass = TrialPass.with_associations.find_by(id: trial_pass_id)
      return if pass.nil?

      case kind.to_s
      when KIND_BOOKING
        deliver_booking_notice!(pass)
      when KIND_CONVERSION
        deliver_conversion_notice!(pass) if pass.referred?
      end
    end

    private

    def deliver_booking_notice!(pass)
      referrer_text =
        if pass.referred?
          banner = Acquisition::Serializers.referrer_banner_from_lead(pass)
          banner ? banner[:referrer_display_name] : "老家长推荐"
        else
          "自然到访"
        end

      Notifications::WechatNotifier.deliver!(
        to: pass.campus,
        template_env_key: "WECHAT_TEMPLATE_TRIAL_PASS_BOOKING",
        default_template_id: "tpl_trial_pass_booking",
        data: {
          thing1: "#{pass.child_nickname}(#{pass.school_name}#{pass.grade}年级)".slice(0, 20),
          character_string2: pass.code,
          date3: pass.planned_visit_date.iso8601,
          phone_number4: pass.phone_number,
          thing5: "推荐:#{referrer_text}".slice(0, 20)
        },
        page: Notifications::WechatNotifier.workspace_path(tab: "leads"),
        context_label: "trial_pass_booking:#{pass.id}"
      )
    end

    def deliver_conversion_notice!(pass)
      Notifications::WechatNotifier.deliver!(
        to: pass.referrer_parent_user,
        template_env_key: "WECHAT_TEMPLATE_REFERRAL_REWARD",
        default_template_id: "tpl_referral_reward",
        data: {
          thing1: "好友#{pass.child_nickname}已正式报名转化".slice(0, 20),
          thing2: (pass.reward_note.presence || "老带新转化奖励已发放").slice(0, 20),
          time3: Display::Formatting.datetime_md_hm(pass.converted_at).to_s
        },
        page: Notifications::WechatNotifier.workspace_path(
          tab: "family",
          student_id: pass.referrer_student_id
        ),
        context_label: "trial_pass_conversion:#{pass.id}"
      )
    end
  end
end
