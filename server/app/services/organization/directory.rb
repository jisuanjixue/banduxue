module Organization
  # Deep domain module owning Campus (校区), SchoolClass (日校班级), CareGroup (晚托组),
  # and Tutor (辅导老师) whitelist reads/mutations across Manager and Tutor perspectives.
  #
  # Enforces in one place:
  # 1. Authoritative `Access::Scope` checks (Brand Owner vs campus-scoped Manager vs Tutor).
  # 2. Nullable foreign-key and boolean normalization.
  # 3. Campus-scoped `Security::ContentModerationGuard` text moderation before DB persistence.
  # 4. Canonical `Organization::Serializers` payload shaping and N+1-free eager loading.
  class Directory
    CAMPUS_ATTR_KEYS = %i[name address contact_phone status].freeze
    CARE_GROUP_ATTR_KEYS = %i[name grade_band_description lead_tutor_user_id].freeze
    SCHOOL_CLASS_ATTR_KEYS = %i[school_name grade class_number].freeze
    TUTOR_ASSIGNMENT_CREATE_KEYS = %i[campus_id care_group_id tutor_name phone_number active].freeze
    TUTOR_ASSIGNMENT_UPDATE_KEYS = %i[tutor_name phone_number campus_id care_group_id active].freeze

    class << self
      # --- Campus (校区) ---

      def list_campuses(access:)
        campuses = access.campuses.includes(:school_classes, :care_groups)
        {
          campuses: campuses.map { |campus| Organization::Serializers.campus(campus) }
        }
      end

      def create_campus!(access:, attributes:, actor: access.user)
        unless access.brand_owner?
          raise Access::DeniedError.new(
            code: "forbidden_role",
            message: "仅品牌负责人可新建直营校区"
          )
        end

        attrs = normalize_attributes(attributes, allowed_keys: CAMPUS_ATTR_KEYS)
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:name], attrs[:address], attrs[:contact_phone] ],
          user: actor
        )

        campus = Campus.create!(attrs)
        { campus: Organization::Serializers.campus(campus) }
      end

      def update_campus!(access:, campus_id:, attributes:, actor: access.user)
        campus = access.load_campus!(campus_id, message: "当前管理员无权修改未授权校区信息")
        attrs = normalize_attributes(attributes, allowed_keys: CAMPUS_ATTR_KEYS)
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:name], attrs[:address], attrs[:contact_phone] ],
          user: actor,
          campus_id: campus.id
        )

        campus.update!(attrs)
        { campus: Organization::Serializers.campus(campus) }
      end

      # --- Care Group (晚托组) ---

      def list_care_groups(access:, campus_id:)
        campus = access.load_campus!(campus_id)
        groups = campus.care_groups.includes(:lead_tutor_user).ordered
        {
          care_groups: groups.map { |group| Organization::Serializers.care_group(group) }
        }
      end

      def create_care_group!(access:, campus_id:, attributes:, actor: access.user)
        campus = access.load_campus!(campus_id)
        attrs = normalize_attributes(
          attributes,
          allowed_keys: CARE_GROUP_ATTR_KEYS,
          nullable_keys: %i[lead_tutor_user_id]
        )
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:name], attrs[:grade_band_description] ],
          user: actor,
          campus_id: campus.id
        )

        care_group = campus.care_groups.create!(attrs)
        { care_group: Organization::Serializers.care_group(care_group) }
      end

      def update_care_group!(access:, care_group_id:, attributes:, actor: access.user)
        care_group = access.authorize_care_group!(care_group_id)
        attrs = normalize_attributes(
          attributes,
          allowed_keys: CARE_GROUP_ATTR_KEYS,
          nullable_keys: %i[lead_tutor_user_id]
        )
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:name], attrs[:grade_band_description] ],
          user: actor,
          campus_id: care_group.campus_id
        )

        care_group.update!(attrs)
        { care_group: Organization::Serializers.care_group(care_group) }
      end

      # --- School Class (日校班级) ---

      def list_school_classes(access:, campus_id:)
        campus = access.load_campus!(campus_id)
        classes = campus.school_classes.ordered
        {
          school_classes: classes.map { |school_class| Organization::Serializers.school_class(school_class) }
        }
      end

      def create_school_class!(access:, campus_id:, attributes:, actor: access.user)
        campus = access.load_campus!(campus_id)
        attrs = normalize_attributes(attributes, allowed_keys: SCHOOL_CLASS_ATTR_KEYS)
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:school_name] ],
          user: actor,
          campus_id: campus.id
        )

        school_class = campus.school_classes.create!(attrs)
        { school_class: Organization::Serializers.school_class(school_class) }
      end

      def update_school_class!(access:, school_class_id:, attributes:, actor: access.user)
        school_class = access.authorize_school_class!(school_class_id)
        attrs = normalize_attributes(attributes, allowed_keys: SCHOOL_CLASS_ATTR_KEYS)
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:school_name] ],
          user: actor,
          campus_id: school_class.campus_id
        )

        school_class.update!(attrs)
        { school_class: Organization::Serializers.school_class(school_class) }
      end

      # --- Tutor Whitelist Assignments (辅导老师白名单) ---

      def list_tutor_assignments(access:, campus_id: nil)
        scope = access.tutor_assignments.includes(:campus, :care_group, user: :user_roles).ordered
        if campus_id.present?
          campus = access.load_campus!(campus_id)
          scope = scope.where(campus_id: campus.id)
        end

        {
          tutor_assignments: scope.map { |assignment| Organization::Serializers.tutor_assignment(assignment) }
        }
      end

      def create_tutor_assignment!(access:, attributes:, actor: access.user)
        attrs = normalize_attributes(attributes, allowed_keys: TUTOR_ASSIGNMENT_CREATE_KEYS)
        campus = access.load_campus!(
          attrs[:campus_id],
          message: "当前管理员无权为未授权校区添加辅导老师白名单"
        )
        care_group =
          if attrs[:care_group_id].present?
            access.authorize_care_group!(attrs[:care_group_id])
          end

        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:tutor_name] ],
          user: actor,
          campus_id: campus.id
        )

        active = attrs.key?(:active) ? ActiveModel::Type::Boolean.new.cast(attrs[:active]) : true
        assignment = Organization::TutorWhitelistManager.create!(
          campus: campus,
          tutor_name: attrs[:tutor_name],
          phone_number: attrs[:phone_number],
          care_group: care_group,
          active: active
        )

        { tutor_assignment: Organization::Serializers.tutor_assignment(assignment) }
      end

      def update_tutor_assignment!(access:, assignment_id:, attributes:, actor: access.user)
        assignment = access.load_tutor_assignment!(
          assignment_id,
          message: "当前管理员无权修改其他校区的辅导老师白名单"
        )
        attrs = normalize_attributes(
          attributes,
          allowed_keys: TUTOR_ASSIGNMENT_UPDATE_KEYS,
          nullable_keys: %i[care_group_id]
        )

        if attrs[:campus_id].present?
          access.authorize_campus!(
            attrs[:campus_id],
            message: "当前管理员无权将辅导老师调拨至未授权校区"
          )
        end
        if attrs[:care_group_id].present?
          target_group = CareGroup.find_by(id: attrs[:care_group_id])
          if target_group.present?
            access.authorize_campus!(
              target_group.campus_id,
              message: "当前账号无权查看或操作其他校区的晚托组"
            )
          end
        end

        # Resolve target campus so live WeChat text moderation picks a valid campus staff openid.
        moderation_campus_id = attrs[:campus_id].presence || assignment.campus_id
        Security::ContentModerationGuard.verify_texts!(
          values: [ attrs[:tutor_name] ],
          user: actor,
          campus_id: moderation_campus_id
        )

        updated = Organization::TutorWhitelistManager.update!(
          assignment: assignment,
          attributes: attrs
        )

        { tutor_assignment: Organization::Serializers.tutor_assignment(updated) }
      end

      # --- Tutor Perspective Overview (辅导老师端组织视图) ---

      def tutor_overview(access:)
        campuses = access.campuses
          .includes(:school_classes, care_groups: :lead_tutor_user)
          .to_a
        responsible_group_ids = access.responsible_care_group_ids

        {
          primary_care_group_id: responsible_group_ids.first,
          assigned_care_group_ids: responsible_group_ids,
          campuses: campuses.map { |campus| serialize_tutor_campus(campus, responsible_group_ids) }
        }
      end

      private

      # Accepts either permitted ActionController::Parameters or plain Hash,
      # slices to allowed keys, and coerces blank nullable foreign keys to nil.
      def normalize_attributes(raw, allowed_keys:, nullable_keys: [])
        hash = raw.respond_to?(:to_h) ? raw.to_h : {}
        attrs = hash.symbolize_keys.slice(*allowed_keys)
        nullable_keys.each do |key|
          attrs[key] = nil if attrs.key?(key) && attrs[key].blank?
        end
        attrs
      end

      def serialize_tutor_campus(campus, responsible_group_ids)
        Organization::Serializers.campus(campus).merge(
          care_groups: campus.care_groups.ordered.map do |group|
            Organization::Serializers.care_group(group, assigned_group_ids: responsible_group_ids)
          end,
          school_classes: campus.school_classes.ordered.map do |school_class|
            Organization::Serializers.school_class(school_class)
          end
        )
      end
    end
  end
end
