require "test_helper"

class ParentInvitationAndFamilySharingTest < ActionDispatch::IntegrationTest
  setup do
    @manager = User.create!(phone_number: "13800004000", display_name: "王店长")
    @manager.user_roles.create!(role: User::MANAGER, active: true)
    @manager_token = login_as_phone("13800004000")

    @campus_a = Campus.create!(name: "实验小学南门总校", address: "文教路 88 号", contact_phone: "13800004000")
    @campus_b = Campus.create!(name: "实验小学东门分校", address: "学府街 12 号", contact_phone: "13800004099")
    @class_a = @campus_a.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    @class_b = @campus_b.school_classes.create!(school_name: "东门小学", grade: 4, class_number: 1)
    @group_a = @campus_a.care_groups.create!(name: "中高年级一组", grade_band_description: "3-6年级")
    @group_b = @campus_b.care_groups.create!(name: "分校一组", grade_band_description: "1-6年级")

    @tutor_a = Organization::TutorWhitelistManager.create!(
      campus: @campus_a,
      tutor_name: "李老师",
      phone_number: "13800004001",
      care_group: @group_a
    )
    @tutor_a_token = login_as_phone("13800004001")

    @tutor_b = Organization::TutorWhitelistManager.create!(
      campus: @campus_b,
      tutor_name: "分校老师",
      phone_number: "13800004002",
      care_group: @group_b
    )
    @tutor_b_token = login_as_phone("13800004002")

    @student_active = Student.create!(
      campus: @campus_a, school_class: @class_a, care_group: @group_a,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 20.days
    )
    @student_expired = Student.create!(
      campus: @campus_a, school_class: @class_a, care_group: @group_a,
      full_name: "陈依依", nickname: "依依", grade: 1, care_expires_on: Date.current - 3.days
    )
    @student_archived = Student.create!(
      campus: @campus_a, school_class: @class_a, care_group: @group_a,
      full_name: "退托学员", nickname: "退托", grade: 2,
      care_expires_on: Date.current - 10.days, lifecycle_status: Student::ARCHIVED
    )
  end

  test "manager and same-campus tutor issue primary invitation for in_care or expired student; invitee unlocks parent role" do
    # Cross-campus tutor cannot issue invitation for campus_a student
    post "/api/v1/staff/students/#{@student_active.id}/parent_invitations",
      headers: auth_headers(@tutor_b_token),
      as: :json
    assert_response :forbidden

    # Archived student cannot be issued binding invitation
    post "/api/v1/staff/students/#{@student_archived.id}/parent_invitations",
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :unprocessable_entity

    # Same-campus tutor issues primary invitation for in_care student
    post "/api/v1/staff/students/#{@student_active.id}/parent_invitations",
      headers: auth_headers(@tutor_a_token),
      as: :json
    assert_response :created
    invite_token = json_body.dig("invitation", "token")
    assert invite_token.present?
    assert_equal "primary_parent", json_body.dig("invitation", "invitation_type")

    # Public preview hides legal full_name and reveals only privacy-safe nickname/grade/campus
    get "/api/v1/parent_invitations/#{invite_token}"
    assert_response :ok
    assert_equal true, json_body.dig("invitation", "valid")
    assert_equal "乐乐", json_body.dig("invitation", "student_nickname")
    assert_nil json_body.dig("invitation", "student_full_name")

    # Guest parent logs in via phone auth, accepts invitation -> unlocks parent role & becomes primary parent
    mom_token = login_as_phone("13900004010")
    post "/api/v1/parent_invitations/#{invite_token}/accept",
      params: { relation_label: "妈妈" },
      headers: auth_headers(mom_token),
      as: :json
    assert_response :ok
    assert_equal false, json_body["already_bound"]
    assert_equal true, json_body.dig("binding", "is_primary")
    assert_equal "妈妈", json_body.dig("binding", "relation_label")
    assert_equal [ "parent" ], json_body.dig("session", "user", "available_roles")
    assert_equal "parent", json_body.dig("session", "user", "active_role")

    # Re-clicking the same invitation by the already-bound parent is idempotent (no duplicate binding)
    assert_no_difference "ParentStudentBinding.count" do
      post "/api/v1/parent_invitations/#{invite_token}/accept",
        params: { relation_label: "妈妈" },
        headers: auth_headers(mom_token),
        as: :json
    end
    assert_response :ok
    assert_equal true, json_body["already_bound"]

    # Another user trying to reuse the consumed one-time primary invitation is rejected
    stranger_token = login_as_phone("13900004099")
    post "/api/v1/parent_invitations/#{invite_token}/accept",
      params: { relation_label: "陌生人" },
      headers: auth_headers(stranger_token),
      as: :json
    assert_response :unprocessable_entity

    # Manager can also issue primary invitation for an expired student (for read-only history access)
    post "/api/v1/staff/students/#{@student_expired.id}/parent_invitations",
      headers: auth_headers(@manager_token),
      as: :json
    assert_response :created
    expired_token = json_body.dig("invitation", "token")

    # Same mom accepts second student's invitation -> now bound to TWO students (multi-child switching!)
    post "/api/v1/parent_invitations/#{expired_token}/accept",
      params: { relation_label: "妈妈" },
      headers: auth_headers(mom_token),
      as: :json
    assert_response :ok

    get "/api/v1/parent/students", headers: auth_headers(mom_token)
    assert_response :ok
    assert_equal 2, json_body["students"].size
    assert_equal [ @student_active.id, @student_expired.id ], json_body["students"].map { |s| s["id"] }
  end

  test "primary parent shares family invite up to max 6 parents, enforces quota cap, and can remove co-parents" do
    # Bind primary parent (1/6)
    post "/api/v1/staff/students/#{@student_active.id}/parent_invitations",
      headers: auth_headers(@manager_token),
      as: :json
    primary_invite = json_body.dig("invitation", "token")
    mom_token = login_as_phone("13900004101")
    post "/api/v1/parent_invitations/#{primary_invite}/accept",
      params: { relation_label: "妈妈" },
      headers: auth_headers(mom_token),
      as: :json
    assert_response :ok

    # Primary parent issues family sharing invitation
    post "/api/v1/parent/students/#{@student_active.id}/family_invitations",
      headers: auth_headers(mom_token),
      as: :json
    assert_response :created
    family_token = json_body.dig("invitation", "token")
    assert_equal 5, json_body.dig("invitation", "remaining_quota")

    # Bind 5 more family members (dad, grandpa, grandma, maternal grandpa, maternal grandma -> total 6/6)
    relations = %w[爸爸 爷爷 奶奶 外公 外婆]
    co_parent_tokens = []
    co_parent_binding_ids = []

    relations.each_with_index do |rel, idx|
      phone = "1390000410#{idx + 2}"
      tok = login_as_phone(phone)
      co_parent_tokens << tok

      post "/api/v1/parent_invitations/#{family_token}/accept",
        params: { relation_label: rel },
        headers: auth_headers(tok),
        as: :json
      assert_response :ok
      assert_equal false, json_body.dig("binding", "is_primary")
      co_parent_binding_ids << json_body.dig("binding", "id")
    end

    # Verify family list reports 6/6 quota
    get "/api/v1/parent/students/#{@student_active.id}/family_members", headers: auth_headers(mom_token)
    assert_response :ok
    assert_equal 6, json_body["bound_count"]
    assert_equal 6, json_body["max_parents"]

    # Issuing a new family invite at 6/6 is rejected with quota error
    post "/api/v1/parent/students/#{@student_active.id}/family_invitations",
      headers: auth_headers(mom_token),
      as: :json
    assert_response :unprocessable_entity
    assert_equal "family_quota_reached", json_body["code"]

    # 7th person attempting to accept is strictly rejected with family_quota_reached
    extra_invitation = ParentBindingInvitation.create!(
      student: @student_active,
      issued_by_user: User.find_by!(phone_number: "13900004101"),
      invitation_type: ParentBindingInvitation::FAMILY_MEMBER,
      expires_at: 24.hours.from_now,
      max_uses: 5
    )
    seventh_token = login_as_phone("13900004109")
    assert_no_difference "ParentStudentBinding.count" do
      post "/api/v1/parent_invitations/#{extra_invitation.token}/accept",
        params: { relation_label: "叔叔" },
        headers: auth_headers(seventh_token),
        as: :json
    end
    assert_response :unprocessable_entity
    assert_equal "family_quota_reached", json_body["code"]

    # Co-parent (dad) CANNOT invite or remove family members (403)
    dad_token = co_parent_tokens.first
    post "/api/v1/parent/students/#{@student_active.id}/family_invitations",
      headers: auth_headers(dad_token),
      as: :json
    assert_response :forbidden

    delete "/api/v1/parent/students/#{@student_active.id}/family_members/#{co_parent_binding_ids.last}",
      headers: auth_headers(dad_token)
    assert_response :forbidden

    # Primary parent removes dad -> quota drops to 5/6 and dad immediately loses parent role access
    delete "/api/v1/parent/students/#{@student_active.id}/family_members/#{co_parent_binding_ids.first}",
      headers: auth_headers(mom_token)
    assert_response :ok
    assert_equal 5, json_body["bound_count"]

    get "/api/v1/parent/students", headers: auth_headers(dad_token)
    assert_response :forbidden
  end

  test "cross-family parent access is strictly rejected with 403 forbidden" do
    # Bind Family A to student_active
    post "/api/v1/staff/students/#{@student_active.id}/parent_invitations",
      headers: auth_headers(@manager_token),
      as: :json
    invite_a = json_body.dig("invitation", "token")
    parent_a_token = login_as_phone("13900004201")
    post "/api/v1/parent_invitations/#{invite_a}/accept",
      params: { relation_label: "妈妈" },
      headers: auth_headers(parent_a_token),
      as: :json
    assert_response :ok

    # Bind Family B to student_expired
    post "/api/v1/staff/students/#{@student_expired.id}/parent_invitations",
      headers: auth_headers(@manager_token),
      as: :json
    invite_b = json_body.dig("invitation", "token")
    parent_b_token = login_as_phone("13900004202")
    post "/api/v1/parent_invitations/#{invite_b}/accept",
      params: { relation_label: "爸爸" },
      headers: auth_headers(parent_b_token),
      as: :json
    assert_response :ok

    # Parent A cannot inspect Family B's student or family members
    get "/api/v1/parent/students/#{@student_expired.id}", headers: auth_headers(parent_a_token)
    assert_response :forbidden

    get "/api/v1/parent/students/#{@student_expired.id}/family_members", headers: auth_headers(parent_a_token)
    assert_response :forbidden

    post "/api/v1/parent/students/#{@student_expired.id}/family_invitations",
      headers: auth_headers(parent_a_token),
      as: :json
    assert_response :forbidden

    # Parent A can inspect own bound student
    get "/api/v1/parent/students/#{@student_active.id}", headers: auth_headers(parent_a_token)
    assert_response :ok
    assert_equal @student_active.id, json_body.dig("student", "id")
  end
end
