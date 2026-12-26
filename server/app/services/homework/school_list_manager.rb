module Homework
  # Deep domain module owning the complete SchoolClass daily shared SchoolHomeworkList lifecycle:
  # overview queries, AI notice-photo OCR draft extraction with 15s fallback,
  # campus-scoped content-moderated mutations, and real-time in_care student synchronization.
  class SchoolListManager
    SAVE_MODES = %w[replace append].freeze
    AI_OCR_MINUTES_RANGE = (5..180).freeze
    HOMEWORK_DATE_ERROR_MESSAGE = "作业日期格式无效，请使用 YYYY-MM-DD 格式"

    class << self
      def fetch(access:, school_class_id: nil, homework_date: nil)
        date = parse_homework_date!(homework_date)
        available_classes = access.available_school_classes.to_a
        selected_class = resolve_school_class(
          access: access,
          available_classes: available_classes,
          school_class_id: school_class_id
        )

        build_overview_payload(
          available_classes: available_classes,
          selected_class: selected_class,
          homework_date: date
        )
      end

      # Parses a homework notice / blackboard photo into unpersisted draft items:
      # 1) Campus/class auth -> 2) WeChat image moderation + private upload ->
      # 3) AiGateway vision OCR (under central 15s seam) -> 4) Campus-scoped text moderation.
      # Degrades gracefully to `ai_fallback` on timeout/error/empty while keeping
      # unsafe images or unsafe extracted text as strict HTTP 422 rejections.
      def parse_photo!(access:, school_class_id:, uploaded_file:, homework_date: nil, actor: access.user)
        date = parse_homework_date!(homework_date)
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
            homework_date: date.iso8601
          }
        )

        raw_items = ai_result[:items] || ai_result[:homework_items]
        draft_items = normalize_ai_draft_items(raw_items)
        if draft_items.empty?
          return parse_photo_fallback_payload(
            reason: "empty",
            message: "照片字迹较模糊，未能识别出明确作业条目，已为您切换为手动快捷添加。",
            asset: asset,
            school_class: school_class,
            homework_date: date
          )
        end

        # Run campus-scoped WeChat text moderation on AI-extracted draft items before returning.
        texts = draft_items.flat_map { |entry| [ entry[:subject], entry[:title] ] }
        Security::ContentModerationGuard.verify_texts!(
          values: texts,
          user: actor,
          campus_id: school_class.campus_id
        )

        {
          ai_status: "parsed",
          fallback_reason: nil,
          fallback_to_manual: false,
          message: "已识别出 #{draft_items.size} 条分科作业草稿，请核对修改后确认保存并同步同班在托学员。",
          source_media_asset_id: asset.id,
          school_class_id: school_class.id,
          homework_date: date.iso8601,
          draft_items: draft_items
        }
      rescue AiGateway::TimeoutError
        parse_photo_fallback_payload(
          reason: "timeout",
          message: "AI 识图响应超时（已达 #{AiGateway.timeout_seconds} 秒上限），已为您切换为手动快捷添加，不阻塞作业清单创建。",
          asset: asset,
          school_class: school_class,
          homework_date: date
        )
      rescue AiGateway::Error
        parse_photo_fallback_payload(
          reason: "error",
          message: "AI 识图服务暂时不可用，已为您切换为手动快捷添加，请直接录入今日作业条目。",
          asset: asset,
          school_class: school_class,
          homework_date: date
        )
      end

      def add_item!(access:, school_class_id:, subject:, title:, homework_date: nil, estimated_minutes: 20, source: HomeworkItem::SOURCE_MANUAL, actor: access.user)
        date = parse_homework_date!(homework_date)
        school_class = access.authorize_school_class!(school_class_id)
        Security::ContentModerationGuard.verify_texts!(
          values: [ subject, title ],
          user: actor,
          campus_id: school_class.campus_id
        )

        created_item = nil
        ActiveRecord::Base.transaction do
          list = find_or_create_list!(school_class: school_class, homework_date: date, actor: actor)
          next_pos = (list.homework_items.maximum(:position) || 0) + 1
          created_item = list.homework_items.create!(
            subject: subject,
            title: title,
            estimated_minutes: HomeworkItem.parse_estimated_minutes!(estimated_minutes, default: 20),
            position: next_pos,
            source: source,
            created_by_user: actor
          )
          list.update!(updated_by_user: actor)
        end

        payload = build_overview_payload(
          available_classes: access.available_school_classes.to_a,
          selected_class: school_class,
          homework_date: date
        )
        payload.merge(item: serialize_item(created_item))
      end

      def save_list!(access:, school_class_id:, items:, homework_date: nil, mode: nil, source_media_asset_id: nil, actor: access.user)
        date = parse_homework_date!(homework_date)
        school_class = access.authorize_school_class!(school_class_id)
        normalized_mode = normalize_save_mode!(mode.presence || "replace")
        normalized_items = normalize_submitted_items!(items)
        source_asset = resolve_source_media_asset!(
          access: access,
          campus_id: school_class.campus_id,
          source_media_asset_id: source_media_asset_id
        )

        texts = normalized_items.flat_map { |entry| [ entry[:subject], entry[:title] ] }
        Security::ContentModerationGuard.verify_texts!(
          values: texts,
          user: actor,
          campus_id: school_class.campus_id
        )

        ActiveRecord::Base.transaction do
          list = find_or_create_list!(
            school_class: school_class,
            homework_date: date,
            actor: actor,
            source_media_asset: source_asset
          )

          base_pos =
            if normalized_mode == "append"
              list.homework_items.maximum(:position) || 0
            else
              list.homework_items.destroy_all
              0
            end

          normalized_items.each_with_index do |entry, idx|
            list.homework_items.create!(
              subject: entry[:subject],
              title: entry[:title],
              estimated_minutes: entry[:estimated_minutes],
              position: base_pos + idx + 1,
              source: entry[:source],
              created_by_user: actor
            )
          end

          update_attrs = { updated_by_user: actor }
          update_attrs[:source_media_asset] = source_asset if source_asset.present?
          list.update!(update_attrs)
        end

        build_overview_payload(
          available_classes: access.available_school_classes.to_a,
          selected_class: school_class,
          homework_date: date
        )
      end

      def remove_item!(access:, item_id:, actor: access.user)
        item = HomeworkItem.includes(school_homework_list: :school_class).find(item_id)
        list = item.school_homework_list
        school_class = access.authorize_school_class!(list.school_class_id)

        ActiveRecord::Base.transaction do
          item.destroy!
          list.update!(updated_by_user: actor)
        end

        build_overview_payload(
          available_classes: access.available_school_classes.to_a,
          selected_class: school_class,
          homework_date: list.homework_date
        )
      end

      private

      def parse_homework_date!(raw_date)
        Input::IsoDate.parse!(raw_date, default: Date.current, message: HOMEWORK_DATE_ERROR_MESSAGE)
      end

      def build_homework_vision_prompt(school_class:)
        <<~PROMPT.strip
          请识别图片中的学校作业通知或黑板板书（#{school_class.full_name}，#{school_class.grade}年级），拆解为分科作业条目数组。
          严格返回 JSON 对象：{"summary":"简短概述","items":[{"subject":"语文|数学|英语|科学|习惯与阅读|其他","title":"具体作业内容","estimated_minutes":20}]}。
          要求：estimated_minutes 为 5 到 180 的整数；若图片模糊无法识别请返回 {"summary":"","items":[]}。
        PROMPT
      end

      def normalize_ai_draft_items(raw_items)
        Array(raw_items).filter_map do |entry|
          next unless entry.is_a?(Hash)

          subject = (entry[:subject] || entry["subject"]).to_s.strip.presence || "其他"
          title = (entry[:title] || entry["title"]).to_s.strip
          next if title.empty?

          minutes = begin
            Integer(entry[:estimated_minutes] || entry["estimated_minutes"] || 20)
              .clamp(AI_OCR_MINUTES_RANGE.begin, AI_OCR_MINUTES_RANGE.end)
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

      def parse_photo_fallback_payload(reason:, message:, asset:, school_class:, homework_date:)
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

      def resolve_school_class(access:, available_classes:, school_class_id:)
        return access.authorize_school_class!(school_class_id) if school_class_id.present?

        available_classes.first
      end

      def find_or_create_list!(school_class:, homework_date:, actor:, source_media_asset: nil)
        ActiveRecord::Base.transaction(requires_new: true) do
          SchoolHomeworkList.find_or_create_by!(
            school_class: school_class,
            homework_date: homework_date
          ) do |record|
            record.campus_id = school_class.campus_id
            record.source_media_asset = source_media_asset
            record.created_by_user = actor
            record.updated_by_user = actor
          end
        end
      rescue ActiveRecord::RecordNotUnique
        SchoolHomeworkList.find_by!(school_class: school_class, homework_date: homework_date)
      end

      def normalize_save_mode!(raw_mode)
        mode = raw_mode.to_s.strip
        unless SAVE_MODES.include?(mode)
          raise DomainError.new(code: "invalid_save_mode", message: "保存模式无效，仅支持 append 或 replace")
        end

        mode
      end

      def resolve_source_media_asset!(access:, campus_id:, source_media_asset_id:)
        return nil if source_media_asset_id.blank?

        asset = MediaAsset.includes(:student).find(source_media_asset_id)
        access.authorize_media!(asset)
        if asset.campus_id != campus_id
          raise Access::DeniedError.new(
            code: "campus_access_denied",
            message: "作业通知照片不属于当前日校班级所属校区"
          )
        end

        if asset.category != "homework_notice" || asset.student_id.present?
          raise DomainError.new(
            code: "invalid_source_media",
            message: "仅允许关联作业通知类照片，不能绑定学员个人隐私媒体文件"
          )
        end

        asset
      end

      def normalize_submitted_items!(raw_items)
        unless raw_items.is_a?(Array)
          raise DomainError.new(code: "invalid_homework_items", message: "请提供有效的作业条目列表")
        end

        raw_items.map do |entry|
          hash = entry.respond_to?(:to_unsafe_h) ? entry.to_unsafe_h : entry
          unless hash.is_a?(Hash)
            raise DomainError.new(code: "invalid_homework_items", message: "作业条目格式无效")
          end

          source = hash["source"] || hash[:source] || HomeworkItem::SOURCE_MANUAL
          source = HomeworkItem::SOURCE_MANUAL unless HomeworkItem::SOURCES.include?(source.to_s)
          {
            subject: (hash["subject"] || hash[:subject]).to_s.strip,
            title: (hash["title"] || hash[:title]).to_s.strip,
            estimated_minutes: HomeworkItem.parse_estimated_minutes!(
              hash["estimated_minutes"] || hash[:estimated_minutes],
              default: 20
            ),
            source: source.to_s
          }
        end
      end

      def build_overview_payload(available_classes:, selected_class:, homework_date:)
        class_ids = available_classes.map(&:id)
        in_care_counts =
          if class_ids.empty?
            {}
          else
            Student.in_care(today: homework_date)
              .where(school_class_id: class_ids)
              .group(:school_class_id)
              .count
          end

        item_counts =
          if class_ids.empty?
            {}
          else
            HomeworkItem.joins(:school_homework_list)
              .where(school_homework_lists: { school_class_id: class_ids, homework_date: homework_date })
              .group("school_homework_lists.school_class_id")
              .count
          end

        serialized_classes = available_classes.map do |sc|
          serialize_school_class(
            sc,
            synced_count: in_care_counts.fetch(sc.id, 0),
            items_count: item_counts.fetch(sc.id, 0)
          )
        end

        if selected_class.nil?
          return {
            homework_date: homework_date.iso8601,
            school_classes: serialized_classes,
            selected_school_class: nil,
            synced_in_care_students_count: 0,
            synced_students: [],
            homework_list: nil,
            subject_presets: HomeworkItem::SUBJECT_PRESETS
          }
        end

        synced_students = Student.in_care(today: homework_date)
          .includes(:care_group)
          .where(campus_id: selected_class.campus_id, school_class_id: selected_class.id)
          .ordered(today: homework_date)
          .to_a

        list = SchoolHomeworkList
          .includes(:homework_items, :updated_by_user)
          .find_by(school_class_id: selected_class.id, homework_date: homework_date)

        {
          homework_date: homework_date.iso8601,
          school_classes: serialized_classes,
          selected_school_class: serialize_school_class(
            selected_class,
            synced_count: synced_students.size,
            items_count: list ? list.homework_items.size : 0
          ),
          synced_in_care_students_count: synced_students.size,
          synced_students: synced_students.map { |s| serialize_synced_student(s) },
          homework_list: serialize_list(list, school_class: selected_class, homework_date: homework_date),
          subject_presets: HomeworkItem::SUBJECT_PRESETS
        }
      end

      def serialize_school_class(school_class, synced_count:, items_count:)
        {
          id: school_class.id,
          campus_id: school_class.campus_id,
          campus_name: school_class.campus.name,
          school_name: school_class.school_name,
          grade: school_class.grade,
          class_number: school_class.class_number,
          full_name: school_class.full_name,
          synced_in_care_students_count: synced_count,
          homework_items_count: items_count
        }
      end

      def serialize_synced_student(student)
        {
          id: student.id,
          full_name: student.full_name,
          nickname: student.nickname,
          care_group_id: student.care_group_id,
          care_group_name: student.care_group.name
        }
      end

      def serialize_list(list, school_class:, homework_date:)
        {
          id: list&.id,
          school_class_id: school_class.id,
          homework_date: homework_date.iso8601,
          source_media_asset_id: list&.source_media_asset_id,
          updated_by_name: list&.updated_by_user&.display_label,
          updated_at: list&.updated_at&.iso8601,
          items: list ? list.homework_items.map { |item| serialize_item(item) } : []
        }
      end

      def serialize_item(item)
        {
          id: item.id,
          subject: item.subject,
          title: item.title,
          estimated_minutes: item.estimated_minutes,
          position: item.position,
          source: item.source
        }
      end
    end
  end
end
