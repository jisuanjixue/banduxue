module Homework
  # Parses a homework notice / blackboard photo into structured draft HomeworkItems
  # via WechatGateway image moderation -> private ActiveStorage -> AiGateway vision ->
  # WechatGateway text moderation. Degrades gracefully to ai_fallback on 15s timeout or AI error.
  class NoticePhotoParser
    def self.call(access:, actor:, school_class_id:, homework_date:, uploaded_file:)
      school_class = access.authorize_school_class!(school_class_id)
      if uploaded_file.blank?
        raise DomainError.new(code: "missing_file", message: "请先拍摄或选择一张学校作业通知照片")
      end

      asset = Media::PrivateMediaUploader.call(
        user: actor,
        access: access,
        uploaded_file: uploaded_file,
        category: "homework_notice",
        campus_id: school_class.campus_id
      )

      image_bytes = asset.file.download
      ai_result = AiGateway.analyze_study_images(
        task: :extract_homework_list,
        images: [
          {
            bytes: image_bytes,
            content_type: asset.file.content_type.presence || "image/jpeg",
            filename: asset.file.filename.to_s
          }
        ],
        prompt: build_homework_vision_prompt(school_class: school_class),
        context: {
          school_class_name: school_class.full_name,
          grade: school_class.grade,
          homework_date: homework_date.iso8601
        }
      )

      raw_items = ai_result[:items] || ai_result[:homework_items]
      draft_items = normalize_draft_items(raw_items)
      if draft_items.empty?
        return fallback_payload(
          reason: "empty",
          message: "照片字迹较模糊，未能识别出明确作业条目，已为您切换为手动快捷添加。",
          asset: asset,
          school_class: school_class,
          homework_date: homework_date
        )
      end

      texts = draft_items.flat_map { |entry| [ entry[:subject], entry[:title] ] }
      Security::ContentModerationGuard.verify_texts!(values: texts, user: actor)

      {
        ai_status: "parsed",
        fallback_reason: nil,
        fallback_to_manual: false,
        message: "已识别出 #{draft_items.size} 条分科作业草稿，请核对修改后确认保存并同步同班在托学员。",
        source_media_asset_id: asset.id,
        school_class_id: school_class.id,
        homework_date: homework_date.iso8601,
        draft_items: draft_items
      }
    rescue AiGateway::TimeoutError
      fallback_payload(
        reason: "timeout",
        message: "AI 识图响应超时（已达 #{AiGateway.timeout_seconds} 秒上限），已为您切换为手动快捷添加，不阻塞作业清单创建。",
        asset: asset,
        school_class: school_class,
        homework_date: homework_date
      )
    rescue AiGateway::Error
      fallback_payload(
        reason: "error",
        message: "AI 识图服务暂时不可用，已为您切换为手动快捷添加，请直接录入今日作业条目。",
        asset: asset,
        school_class: school_class,
        homework_date: homework_date
      )
    end

    def self.build_homework_vision_prompt(school_class:)
      <<~PROMPT.strip
        请识别图片中的学校作业通知或黑板板书（#{school_class.full_name}，#{school_class.grade}年级），拆解为分科作业条目数组。
        严格返回 JSON 对象：{"summary":"简短概述","items":[{"subject":"语文|数学|英语|科学|习惯与阅读|其他","title":"具体作业内容","estimated_minutes":20}]}。
        要求：estimated_minutes 为 5 到 180 的整数；若图片模糊无法识别请返回 {"summary":"","items":[]}。
      PROMPT
    end
    private_class_method :build_homework_vision_prompt

    def self.normalize_draft_items(raw_items)
      Array(raw_items).filter_map do |entry|
        next unless entry.is_a?(Hash)

        subject = (entry[:subject] || entry["subject"]).to_s.strip.presence || "其他"
        title = (entry[:title] || entry["title"]).to_s.strip
        next if title.empty?

        minutes = begin
          Integer(entry[:estimated_minutes] || entry["estimated_minutes"] || 20).clamp(5, 180)
        rescue ArgumentError, TypeError
          20
        end

        {
          subject: subject.slice(0, 30),
          title: title.slice(0, 200),
          estimated_minutes: minutes,
          source: HomeworkItem::SOURCE_AI_OCR
        }
      end
    end
    private_class_method :normalize_draft_items

    def self.fallback_payload(reason:, message:, asset:, school_class:, homework_date:)
      {
        ai_status: "ai_fallback",
        fallback_reason: reason,
        fallback_to_manual: true,
        message: message,
        source_media_asset_id: asset&.id,
        school_class_id: school_class.id,
        homework_date: homework_date.iso8601,
        draft_items: []
      }
    end
    private_class_method :fallback_payload
  end
end
