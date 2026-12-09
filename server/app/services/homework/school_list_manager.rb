module Homework
  # Deep domain module owning SchoolClass daily shared SchoolHomeworkList queries,
  # content-moderated mutations, and real-time in_care student synchronization.
  class SchoolListManager
    SAVE_MODES = %w[replace append].freeze

    class << self
      def fetch(access:, school_class_id: nil, homework_date: Date.current)
        available_classes = access.available_school_classes.to_a
        selected_class = resolve_school_class(
          access: access,
          available_classes: available_classes,
          school_class_id: school_class_id
        )

        build_overview_payload(
          available_classes: available_classes,
          selected_class: selected_class,
          homework_date: homework_date
        )
      end

      def add_item!(access:, actor:, school_class_id:, homework_date:, subject:, title:, estimated_minutes: 20, source: HomeworkItem::SOURCE_MANUAL)
        school_class = access.authorize_school_class!(school_class_id)
        Security::ContentModerationGuard.verify_texts!(values: [ subject, title ], user: actor)

        created_item = nil
        ActiveRecord::Base.transaction do
          list = find_or_create_list!(school_class: school_class, homework_date: homework_date, actor: actor)
          next_pos = (list.homework_items.maximum(:position) || 0) + 1
          created_item = list.homework_items.create!(
            subject: subject,
            title: title,
            estimated_minutes: parse_estimated_minutes!(estimated_minutes),
            position: next_pos,
            source: source,
            created_by_user: actor
          )
          list.update!(updated_by_user: actor)
        end

        payload = build_overview_payload(
          available_classes: access.available_school_classes.to_a,
          selected_class: school_class,
          homework_date: homework_date
        )
        payload.merge(item: serialize_item(created_item))
      end

      def save_list!(access:, actor:, school_class_id:, homework_date:, items:, mode: "replace", source_media_asset_id: nil)
        school_class = access.authorize_school_class!(school_class_id)
        normalized_mode = normalize_save_mode!(mode)
        normalized_items = normalize_submitted_items!(items)
        source_asset = resolve_source_media_asset!(
          access: access,
          campus_id: school_class.campus_id,
          source_media_asset_id: source_media_asset_id
        )

        texts = normalized_items.flat_map { |entry| [ entry[:subject], entry[:title] ] }
        Security::ContentModerationGuard.verify_texts!(values: texts, user: actor)

        ActiveRecord::Base.transaction do
          list = find_or_create_list!(
            school_class: school_class,
            homework_date: homework_date,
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
          homework_date: homework_date
        )
      end

      def remove_item!(access:, actor:, item_id:)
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

      def student_homework(access:, student_id:, homework_date: Date.current)
        student = Student.includes(:campus, :school_class, :care_group).find(student_id)
        access.authorize_student!(student)

        active_sync = student.in_care_on?(today: homework_date)
        list = active_sync ? SchoolHomeworkList.for_student_on(student: student, date: homework_date) : nil

        {
          homework_date: homework_date.iso8601,
          student: {
            id: student.id,
            full_name: student.full_name,
            nickname: student.nickname,
            grade: student.grade,
            lifecycle_status: student.effective_lifecycle_status(today: homework_date),
            school_class_id: student.school_class_id,
            school_class_name: student.school_class.full_name,
            care_group_id: student.care_group_id,
            care_group_name: student.care_group.name
          },
          synced_active: active_sync,
          school_homework_list_id: list&.id,
          items: list ? list.homework_items.map { |i| serialize_item(i) } : []
        }
      end

      private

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
            estimated_minutes: parse_estimated_minutes!(hash["estimated_minutes"] || hash[:estimated_minutes] || 20),
            source: source.to_s
          }
        end
      end

      def parse_estimated_minutes!(raw_value)
        minutes = Integer(raw_value.presence || 20)
        unless minutes.between?(1, 180)
          raise DomainError.new(code: "invalid_estimated_minutes", message: "预计耗时需在 1 至 180 分钟之间")
        end

        minutes
      rescue ArgumentError, TypeError
        raise DomainError.new(code: "invalid_estimated_minutes", message: "请输入有效的预计耗时分钟数")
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
