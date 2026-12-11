require "base64"

module Acquisition
  # Deep domain module assembling privacy-scrubbed progress poster render packets
  # and WeChat unlimited referral QR codes (`getwxacodeunlimit`) for bound parents.
  #
  # Hard privacy invariants:
  # - NEVER emits student legal full_name, day-school name, or school_class name.
  # - ONLY exposes approved `handwriting_sample` private signed URLs from `sent` reports (no face/general photos).
  # - Encodes parent + student + campus attribution into compact `scene` (<= 32 chars) via LeadAttribution.
  class ProgressPosterService
    THEME_GROWTH_REPORT = "growth_report"
    THEME_DAILY_REPORT = "daily_report"
    THEME_BADGE = "badge"
    THEMES = [ THEME_GROWTH_REPORT, THEME_DAILY_REPORT, THEME_BADGE ].freeze

    THEME_LABELS = {
      THEME_GROWTH_REPORT => "成长与字迹对比卡",
      THEME_DAILY_REPORT => "今日学情进步卡",
      THEME_BADGE => "习惯荣誉勋章卡"
    }.freeze

    QRCODE_PAGE_PATH = Notifications::WechatNotifier::WORKSPACE_PAGE_PATH
    QRCODE_WIDTH_PX = 280

    class << self
      def build_payload!(
        access:,
        parent_user:,
        student_id:,
        theme: nil,
        daily_report_id: nil,
        growth_report_id: nil,
        student_badge_id: nil
      )
        student, binding_record = access.authorize_parent_student_binding!(student_id)
        if student.effective_lifecycle_status(today: Date.current) == Student::ARCHIVED
          raise DomainError.new(code: "student_archived", message: "已归档学员暂不支持生成晒娃进步海报")
        end

        resolved_theme = resolve_theme(
          raw_theme: theme,
          daily_report_id: daily_report_id,
          growth_report_id: growth_report_id,
          student_badge_id: student_badge_id
        )

        sent_growth_report = load_sent_growth_report(student: student, growth_report_id: growth_report_id)
        sent_daily_report = load_sent_daily_report(student: student, daily_report_id: daily_report_id)
        unlocked_badges = student.student_badges.ordered.to_a
        featured_badge = pick_featured_badge(unlocked_badges: unlocked_badges, student_badge_id: student_badge_id)
        mastered_mistakes_total = student.mistake_records.where(status: MistakeRecord::STATUS_MASTERED).count

        referrer_display_name = Acquisition::LeadAttribution.display_label(
          nickname: student.nickname,
          relation_label: binding_record.relation_label
        )

        scene = Acquisition::LeadAttribution.encode(
          parent_user_id: parent_user.id,
          student_id: student.id,
          campus_id: student.campus_id
        )
        qr_payload = generate_and_store_qrcode!(
          parent_user: parent_user,
          student: student,
          scene: scene,
          referrer_display_name: referrer_display_name
        )

        handwriting = build_handwriting_comparison(student: student, growth_report: sent_growth_report)
        headline, tagline, metrics, raw_excerpt = build_theme_content(
          theme: resolved_theme,
          student: student,
          growth_report: sent_growth_report,
          daily_report: sent_daily_report,
          featured_badge: featured_badge,
          unlocked_badges: unlocked_badges,
          mastered_mistakes_total: mastered_mistakes_total
        )

        share_path = Notifications::WechatNotifier.workspace_path(scene: scene, leading_slash: true)

        {
          privacy_protected: true,
          privacy_badge_text: "隐私脱敏已开启：仅展示小名，自动隐藏真实大名与日校班级",
          theme: resolved_theme,
          theme_label: THEME_LABELS.fetch(resolved_theme),
          student_nickname: student.nickname,
          grade: student.grade,
          grade_label: "#{student.grade}年级",
          referrer_display_name: referrer_display_name,
          headline: headline,
          highlight_tagline: tagline,
          metrics: metrics,
          unlocked_badges: unlocked_badges.first(3).map do |sb|
            {
              student_badge_id: sb.id,
              name: sb.badge_name_snapshot,
              icon_key: sb.badge_icon_key_snapshot,
              unlocked_on: sb.unlocked_on&.iso8601
            }
          end,
          handwriting_comparison: handwriting,
          teacher_excerpt: sanitize_minor_text(raw_excerpt, student: student),
          qrcode: qr_payload,
          share_card: Acquisition::Serializers.parent_referral_share_card(
            parent_user: parent_user,
            student: student,
            binding_record: binding_record
          ).merge(
            referral_code: scene,
            share_title: "#{referrer_display_name}晒出#{student.nickname}的晚托习惯进步海报，邀您免费体验 AI 错题诊断",
            share_subtitle: "隐私脱敏分享 · 扫码或点开卡片即可领取线下《试托体验卡》",
            share_path: share_path,
            button_text: "转发给微信好友",
            dev_preview_path: share_path
          )
        }
      end

      private

      def resolve_theme(raw_theme:, daily_report_id:, growth_report_id:, student_badge_id:)
        cleaned = raw_theme.to_s.strip
        return cleaned if THEMES.include?(cleaned)
        return THEME_BADGE if student_badge_id.present?
        return THEME_DAILY_REPORT if daily_report_id.present?
        return THEME_GROWTH_REPORT if growth_report_id.present?

        THEME_GROWTH_REPORT
      end

      def load_sent_growth_report(student:, growth_report_id:)
        scope = student.growth_reports.sent.with_associations.recent_first
        if growth_report_id.present?
          scope.find_by(id: growth_report_id.to_i) || scope.first
        else
          scope.first
        end
      end

      def load_sent_daily_report(student:, daily_report_id:)
        scope = student.daily_reports.where(status: DailyReport::STATUS_SENT).order(report_date: :desc, id: :desc)
        if daily_report_id.present?
          scope.find_by(id: daily_report_id.to_i) || scope.first
        else
          scope.first
        end
      end

      def pick_featured_badge(unlocked_badges:, student_badge_id:)
        return nil if unlocked_badges.empty?

        if student_badge_id.present?
          unlocked_badges.find { |b| b.id == student_badge_id.to_i } || unlocked_badges.last
        else
          unlocked_badges.last
        end
      end

      def build_handwriting_comparison(student:, growth_report:)
        early_asset = growth_report&.early_handwriting_media_asset
        early_date = growth_report&.early_handwriting_date
        latest_asset = growth_report&.latest_handwriting_media_asset
        latest_date = growth_report&.latest_handwriting_date

        # Fallback: pick earliest & latest approved handwriting samples strictly from SENT DailyReports.
        if early_asset.nil? && latest_asset.nil?
          sent_samples = DailyReportPhoto
            .joins(:daily_report)
            .includes(:daily_report, media_asset: { file_attachment: :blob })
            .where(is_handwriting_sample: true, daily_reports: { student_id: student.id, status: DailyReport::STATUS_SENT })
            .order("daily_reports.report_date ASC, daily_report_photos.id ASC")
            .to_a

          if sent_samples.any?
            early_photo = sent_samples.first
            latest_photo = sent_samples.size > 1 ? sent_samples.last : nil
            early_asset = early_photo.media_asset
            early_date = early_photo.daily_report.report_date
            latest_asset = latest_photo&.media_asset
            latest_date = latest_photo&.daily_report&.report_date
          end
        end

        early_payload = serialize_handwriting_slot(asset: early_asset, report_date: early_date)
        latest_payload = serialize_handwriting_slot(asset: latest_asset, report_date: latest_date)

        {
          available: early_payload.present? || latest_payload.present?,
          early: early_payload,
          latest: latest_payload
        }
      end

      def serialize_handwriting_slot(asset:, report_date:)
        signed = asset&.signed_payload
        return nil if signed.nil?

        signed.merge(report_date: report_date&.iso8601)
      end

      def build_theme_content(theme:, student:, growth_report:, daily_report:, featured_badge:, unlocked_badges:, mastered_mistakes_total:)
        points_balance = student.habit_points_balance.to_i
        points_total = student.habit_points_total_earned.to_i

        case theme
        when THEME_DAILY_REPORT
          duration_min = daily_report_duration_minutes(student: student, daily_report: daily_report)
          daily_points = daily_report&.habit_point_ledger&.points_delta.to_i
          headline = "#{student.nickname} 同学今日学情打卡"
          tagline = "高效专注作业 · 习惯点滴可见"
          metrics = [
            { label: "当日作业用时", value: duration_min.positive? ? duration_min.to_s : "--", unit: duration_min.positive? ? "分钟" : "" },
            { label: "累计攻克错题", value: mastered_mistakes_total.to_s, unit: "道" },
            { label: daily_points.positive? ? "今日习惯加分" : "可用习惯积分", value: daily_points.positive? ? "+#{daily_points}" : points_balance.to_s, unit: "分" }
          ]
          excerpt = daily_report&.ai_highlight.presence || "今日按计划完成作业并坚持认真订正，养成自主检查好习惯。"
          [ headline, tagline, metrics, excerpt ]
        when THEME_BADGE
          badge_name = featured_badge&.badge_name_snapshot.presence || "坚持习惯小明星"
          headline = "#{student.nickname} 点亮「#{badge_name}」"
          tagline = "日积月累习惯积分 · 荣誉勋章见证成长"
          metrics = [
            { label: "已点亮勋章", value: unlocked_badges.size.to_s, unit: "枚" },
            { label: "累计习惯积分", value: points_total.to_s, unit: "分" },
            { label: "累计攻克错题", value: mastered_mistakes_total.to_s, unit: "道" }
          ]
          excerpt = "通过每日作业专注、工整书写与主动订正，已累计获得 #{points_total} 习惯积分并点亮 #{unlocked_badges.size} 枚阶段勋章。"
          [ headline, tagline, metrics, excerpt ]
        else
          stats = (growth_report&.stats_snapshot || {}).stringify_keys
          avg_min = stats["avg_daily_duration_minutes"].to_i
          delta_min = stats["duration_delta_minutes"]
          period_mastered = stats["mastered_mistakes_count"].to_i
          shown_mastered = period_mastered.positive? ? period_mastered : mastered_mistakes_total

          duration_metric =
            if delta_min.is_a?(Integer) && delta_min.negative?
              { label: "作业效率提速", value: delta_min.abs.to_s, unit: "分钟" }
            else
              { label: "日均作业耗时", value: avg_min.positive? ? avg_min.to_s : "--", unit: avg_min.positive? ? "分钟" : "" }
            end

          headline = "#{student.nickname} 同学阶段成长见证"
          tagline = "高效专注 + 错题巩固 + 工整书写"
          metrics = [
            duration_metric,
            { label: "攻克错题数", value: shown_mastered.to_s, unit: "道" },
            { label: "累计习惯积分", value: points_total.to_s, unit: "分" }
          ]
          excerpt = growth_report&.ai_summary.presence || "近期坚持按时完成作业、认真订正错题并保持工整书写，学习习惯稳步提升。"
          [ headline, tagline, metrics, excerpt ]
        end
      end

      def daily_report_duration_minutes(student:, daily_report:)
        return 0 if daily_report.nil?

        student.student_homework_tasks
          .where(homework_date: daily_report.report_date, exempt: false)
          .sum(:duration_minutes)
          .to_i
      end

      def generate_and_store_qrcode!(parent_user:, student:, scene:, referrer_display_name:)
        expected_filename = "referral_qr_#{scene}.png"

        # Reuse cached private QR MediaAsset for the same deterministic (parent, student, scene)
        # so repeated GETs and theme switches never bloat storage or hammer WechatGateway.
        existing_asset = MediaAsset.includes(file_attachment: :blob)
          .where(
            owner_user_id: parent_user.id,
            student_id: student.id,
            campus_id: student.campus_id,
            category: "referral_qrcode"
          )
          .order(id: :desc)
          .find { |a| a.file.attached? && a.file.filename.to_s == expected_filename }

        if existing_asset.present?
          asset = existing_asset
          bytes = asset.file.download.to_s.b
          content_type = asset.file.content_type.presence || "image/png"
        else
          qr = WechatGateway.generate_unlimited_qrcode(
            scene: scene,
            page: QRCODE_PAGE_PATH,
            width: QRCODE_WIDTH_PX
          )
          bytes = qr.fetch(:bytes).to_s.b
          content_type = qr[:content_type].presence || "image/png"

          asset = Media::PrivateMediaUploader.store_generated!(
            owner_user: parent_user,
            student: student,
            campus_id: student.campus_id,
            category: "referral_qrcode",
            bytes: bytes,
            filename: expected_filename,
            content_type: content_type
          )
        end

        {
          scene: scene,
          page: QRCODE_PAGE_PATH,
          referral_code: scene,
          content_type: content_type,
          data_uri: "data:#{content_type};base64,#{Base64.strict_encode64(bytes)}",
          media_asset: asset.signed_payload,
          caption_title: "长按扫码 · 免费测一测孩子错题薄弱点",
          caption_subtitle: "赠好朋友线下《试托体验卡》（#{referrer_display_name}推荐）"
        }
      end

      # Defensively scrub student full legal name and day-school / class identifiers from free-text excerpts.
      def sanitize_minor_text(raw_text, student:)
        text = raw_text.to_s.strip
        return "" if text.empty?

        if student.full_name.present? && student.full_name != student.nickname
          text = text.gsub(student.full_name, student.nickname)
        end

        school_class = student.school_class
        if school_class.present?
          g = school_class.grade.to_i
          c = school_class.class_number.to_i
          chinese_grade = g.between?(1, 6) ? %w[一 二 三 四 五 六][g - 1] : nil
          patterns = [
            school_class.respond_to?(:display_name) ? school_class.display_name : nil,
            school_class.school_name.present? && chinese_grade ? "#{school_class.school_name}#{chinese_grade}年级#{c}班" : nil,
            chinese_grade ? "#{chinese_grade}年级#{c}班" : nil,
            chinese_grade ? "#{chinese_grade}(#{c})班" : nil,
            chinese_grade ? "#{chinese_grade}（#{c}）班" : nil,
            g.between?(1, 6) ? "#{g}年级#{c}班" : nil,
            g.between?(1, 6) ? "#{g}(#{c})班" : nil,
            g.between?(1, 6) ? "#{g}（#{c}）班" : nil,
            g.between?(1, 6) ? "#{g}-#{c}班" : nil,
            g.between?(1, 6) ? "#{g}.#{c}班" : nil,
            school_class.school_name.presence
          ].compact.uniq.sort_by { |s| -s.length }

          patterns.each do |sensitive|
            text = text.gsub(sensitive, "校内")
          end
        end

        text.gsub(/校内+/, "校内").slice(0, 72)
      end
    end
  end
end
