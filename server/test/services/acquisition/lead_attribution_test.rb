require "test_helper"

class AcquisitionLeadAttributionTest < ActiveSupport::TestCase
  test "resolves canonical, legacy, campus-scoped, and explicit referral params while rejecting archived or mismatched campus" do
    fixture = build_fixture

    # Compact code rp<pid>s<sid>
    code = Acquisition::LeadAttribution.encode(parent_user_id: fixture[:mom].id, student_id: fixture[:stu_lele].id)
    resolved = Acquisition::LeadAttribution.resolve(Acquisition::LeadAttribution.from_params(ref: code))
    assert_equal code, resolved[:referral_code]
    assert_equal "乐乐妈妈", resolved[:referrer_display_name]
    assert_equal "同班家长推荐 · 乐乐妈妈邀您体验", resolved[:endorsement_label]

    # Campus-scoped QR scene rp<pid>s<sid>c<cid>
    scene = Acquisition::LeadAttribution.encode(
      parent_user_id: fixture[:mom].id,
      student_id: fixture[:stu_lele].id,
      campus_id: fixture[:campus_open].id
    )
    resolved_scene = Acquisition::LeadAttribution.resolve(Acquisition::LeadAttribution.from_params(scene: scene))
    assert_equal scene, resolved_scene[:referral_code]
    assert_equal fixture[:campus_open].id, resolved_scene[:campus].id

    # Forged campus ID in scene is rejected
    bad_scene = Acquisition::LeadAttribution.encode(
      parent_user_id: fixture[:mom].id,
      student_id: fixture[:stu_lele].id,
      campus_id: fixture[:campus_closed].id
    )
    assert_nil Acquisition::LeadAttribution.resolve(scene: bad_scene)

    # Explicit referrer_parent_id + referrer_student_id works
    explicit = Acquisition::LeadAttribution.resolve(
      referrer_parent_id: fixture[:mom].id,
      referrer_student_id: fixture[:stu_lele].id
    )
    assert_equal fixture[:mom].id, explicit[:parent_user].id

    # Archived student referral is rejected
    archived_code = Acquisition::LeadAttribution.encode(
      parent_user_id: fixture[:other_mom].id,
      student_id: fixture[:stu_archived].id
    )
    assert_nil Acquisition::LeadAttribution.resolve(referral_code: archived_code)
  end

  test "record_authorization! locks FIRST valid bound-parent attribution immutably and builds canonical snapshot attributes" do
    fixture = build_fixture
    guest = User.create!(phone_number: "13966667777", display_name: "潜客家长")

    first_code = Acquisition::LeadAttribution.encode(parent_user_id: fixture[:mom].id, student_id: fixture[:stu_lele].id)
    second_code = Acquisition::LeadAttribution.encode(parent_user_id: fixture[:other_mom].id, student_id: fixture[:stu_active_2].id)

    # First login with organic (no referral) creates unclaimed GuestLead
    lead = Acquisition::LeadAttribution.record_authorization!(user: guest)
    assert_equal "13966667777", lead.phone_number
    assert_equal "139****7777", lead.masked_phone
    assert_equal false, lead.referred?

    # First valid referral claims the unclaimed GuestLead
    claimed = Acquisition::LeadAttribution.record_authorization!(user: guest, referral: { referral_code: first_code })
    assert_equal lead.id, claimed.id
    assert_equal fixture[:mom].id, claimed.referrer_parent_user_id
    assert_equal fixture[:stu_lele].id, claimed.referrer_student_id
    assert_equal "妈妈", claimed.referrer_relation_label
    assert claimed.first_referred_at.present?

    # Subsequent login with a second valid referral NEVER overwrites the locked first referrer
    locked = Acquisition::LeadAttribution.record_authorization!(user: guest, referral: { referral_code: second_code })
    assert_equal lead.id, locked.id
    assert_equal fixture[:mom].id, locked.referrer_parent_user_id
    assert_equal fixture[:stu_lele].id, locked.referrer_student_id

    # Canonical snapshot attributes include exact columns for GuestDiagnosis & TrialPass
    diag_snap = Acquisition::LeadAttribution.snapshot_attributes(locked)
    assert_equal(
      {
        referrer_parent_user_id: fixture[:mom].id,
        referrer_student_id: fixture[:stu_lele].id,
        referrer_campus_id: fixture[:campus_open].id
      },
      diag_snap
    )
    pass_snap = Acquisition::LeadAttribution.snapshot_attributes(locked, include_code: true)
    assert_equal "妈妈", pass_snap[:referrer_relation_label]
    assert_equal first_code, pass_snap[:referral_code]
  end

  test "open_campuses_payload excludes closed campuses and Display::Formatting.mask_phone guards short inputs" do
    fixture = build_fixture

    payload = Acquisition::LeadAttribution.open_campuses_payload(preferred_campus_id: fixture[:campus_open].id)
    assert_equal [ fixture[:campus_open].id ], payload[:campuses].map { |c| c[:id] }
    assert_equal fixture[:campus_open].id, payload[:default_campus_id]

    fallback = Acquisition::LeadAttribution.open_campuses_payload(preferred_campus_id: fixture[:campus_closed].id)
    assert_equal fixture[:campus_open].id, fallback[:default_campus_id]

    assert_equal "139****8888", Display::Formatting.mask_phone("13912348888")
    assert_equal "", Display::Formatting.mask_phone("12345")
    assert_equal "", Display::Formatting.mask_phone(nil)
  end

  private

  def build_fixture
    campus_open = Campus.create!(name: "南门在营校区", address: "文教路 1 号", contact_phone: "020-11112222", status: "open")
    campus_closed = Campus.create!(name: "停业旧校区", address: "旧路 2 号", contact_phone: "020-00001111", status: "closed")
    school_class = campus_open.school_classes.create!(school_name: "实验小学", grade: 3, class_number: 2)
    care_group = campus_open.care_groups.create!(name: "三年级组", grade_band_description: "3-4年级")

    stu_lele = Student.create!(
      campus: campus_open, school_class: school_class, care_group: care_group,
      full_name: "陈乐乐", nickname: "乐乐", grade: 3, care_expires_on: Date.current + 30.days
    )
    stu_active_2 = Student.create!(
      campus: campus_open, school_class: school_class, care_group: care_group,
      full_name: "林朵朵", nickname: "朵朵", grade: 3, care_expires_on: Date.current + 30.days
    )
    stu_archived = Student.create!(
      campus: campus_open, school_class: school_class, care_group: care_group,
      full_name: "王归档", nickname: "小档", grade: 3, care_expires_on: Date.current - 5.days,
      lifecycle_status: Student::ARCHIVED
    )

    mom = User.create!(phone_number: "13800190001", display_name: "乐乐妈妈")
    mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_lele, user: mom, relation_label: "妈妈", is_primary: true)

    other_mom = User.create!(phone_number: "13800190002", display_name: "朵朵妈妈")
    other_mom.user_roles.create!(role: User::PARENT, active: true)
    ParentStudentBinding.create!(student: stu_active_2, user: other_mom, relation_label: "妈妈", is_primary: true)
    ParentStudentBinding.create!(student: stu_archived, user: other_mom, relation_label: "妈妈", is_primary: true)

    {
      campus_open: campus_open,
      campus_closed: campus_closed,
      stu_lele: stu_lele,
      stu_active_2: stu_active_2,
      stu_archived: stu_archived,
      mom: mom,
      other_mom: other_mom
    }
  end
end
