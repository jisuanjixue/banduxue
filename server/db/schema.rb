# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_17_112000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.string "name", null: false
    t.string "record_type", null: false
    t.bigint "record_id", null: false
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.string "key", null: false
    t.string "filename", null: false
    t.string "content_type"
    t.text "metadata"
    t.string "service_name", null: false
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.datetime "created_at", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "attendance_records", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "campus_id", null: false
    t.bigint "care_group_id", null: false
    t.date "attendance_date", null: false
    t.string "status", limit: 20, default: "pending", null: false
    t.datetime "arrived_at"
    t.bigint "arrived_by_user_id"
    t.boolean "arrived_is_cross_group", default: false, null: false
    t.datetime "departed_at"
    t.bigint "departed_by_user_id"
    t.boolean "departed_is_cross_group", default: false, null: false
    t.bigint "operator_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["arrived_by_user_id"], name: "index_attendance_records_on_arrived_by_user_id"
    t.index ["campus_id", "care_group_id", "attendance_date"], name: "index_attendance_records_on_campus_group_date"
    t.index ["campus_id"], name: "index_attendance_records_on_campus_id"
    t.index ["care_group_id"], name: "index_attendance_records_on_care_group_id"
    t.index ["departed_by_user_id"], name: "index_attendance_records_on_departed_by_user_id"
    t.index ["operator_user_id"], name: "index_attendance_records_on_operator_user_id"
    t.index ["student_id", "attendance_date"], name: "index_attendance_records_unique_student_date", unique: true
    t.index ["student_id"], name: "index_attendance_records_on_student_id"
  end

  create_table "campuses", force: :cascade do |t|
    t.string "name", null: false
    t.string "address", default: "", null: false
    t.string "contact_phone", default: "", null: false
    t.string "status", default: "open", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "care_groups", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.string "name", null: false
    t.string "grade_band_description", default: "", null: false
    t.bigint "lead_tutor_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "name"], name: "index_care_groups_on_campus_id_and_name", unique: true
    t.index ["campus_id"], name: "index_care_groups_on_campus_id"
    t.index ["lead_tutor_user_id"], name: "index_care_groups_on_lead_tutor_user_id"
  end

  create_table "daily_report_photos", force: :cascade do |t|
    t.bigint "daily_report_id", null: false
    t.bigint "media_asset_id", null: false
    t.boolean "is_handwriting_sample", default: false, null: false
    t.boolean "contains_mistake", default: false, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["daily_report_id", "media_asset_id"], name: "idx_daily_report_photos_unique", unique: true
    t.index ["daily_report_id", "position", "id"], name: "idx_daily_report_photos_order"
    t.index ["daily_report_id"], name: "index_daily_report_photos_on_daily_report_id"
    t.index ["media_asset_id"], name: "index_daily_report_photos_on_media_asset_id"
  end

  create_table "daily_reports", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "care_group_id", null: false
    t.date "report_date", null: false
    t.string "grade_band", limit: 20, null: false
    t.string "status", limit: 30, default: "collecting", null: false
    t.bigint "voice_media_asset_id"
    t.text "voice_transcript"
    t.text "tutor_notes"
    t.text "ai_highlight"
    t.text "ai_detail"
    t.text "ai_advice"
    t.string "ai_fallback_reason", limit: 30
    t.string "ai_fallback_message", limit: 200
    t.boolean "used_standard_template", default: false, null: false
    t.jsonb "homework_summary_snapshot", default: {}, null: false
    t.bigint "operator_user_id", null: false
    t.bigint "sent_by_user_id"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "first_read_at"
    t.bigint "first_read_by_user_id"
    t.string "first_read_by_label", limit: 40
    t.string "parent_reaction", limit: 60
    t.datetime "parent_reacted_at"
    t.bigint "parent_reacted_by_user_id"
    t.string "parent_reacted_by_label", limit: 40
    t.string "next_day_note", limit: 200
    t.datetime "next_day_note_submitted_at"
    t.bigint "next_day_note_by_user_id"
    t.string "next_day_note_by_label", limit: 40
    t.datetime "next_day_note_acknowledged_at"
    t.bigint "next_day_note_acknowledged_by_user_id"
    t.jsonb "selected_habit_rule_ids", default: [], null: false
    t.index ["campus_id", "report_date", "status"], name: "idx_daily_reports_campus_date_status"
    t.index ["campus_id"], name: "index_daily_reports_on_campus_id"
    t.index ["care_group_id"], name: "index_daily_reports_on_care_group_id"
    t.index ["first_read_by_user_id"], name: "index_daily_reports_on_first_read_by_user_id"
    t.index ["next_day_note_acknowledged_by_user_id"], name: "index_daily_reports_on_next_day_note_acknowledged_by_user_id"
    t.index ["next_day_note_by_user_id"], name: "index_daily_reports_on_next_day_note_by_user_id"
    t.index ["operator_user_id"], name: "index_daily_reports_on_operator_user_id"
    t.index ["parent_reacted_by_user_id"], name: "index_daily_reports_on_parent_reacted_by_user_id"
    t.index ["sent_by_user_id"], name: "index_daily_reports_on_sent_by_user_id"
    t.index ["student_id", "report_date"], name: "idx_daily_reports_pinned_notes", where: "(((status)::text = 'sent'::text) AND (next_day_note IS NOT NULL) AND ((next_day_note)::text <> ''::text))"
    t.index ["student_id", "report_date"], name: "idx_daily_reports_student_date", unique: true
    t.index ["student_id"], name: "index_daily_reports_on_student_id"
    t.index ["voice_media_asset_id"], name: "index_daily_reports_on_voice_media_asset_id"
  end

  create_table "growth_reports", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.string "period_type", limit: 20, null: false
    t.date "period_start_on", null: false
    t.date "period_end_on", null: false
    t.string "status", limit: 30, default: "ai_generating", null: false
    t.string "title", limit: 120, null: false
    t.jsonb "stats_snapshot", default: {}, null: false
    t.bigint "early_handwriting_photo_id"
    t.bigint "early_handwriting_media_asset_id"
    t.date "early_handwriting_date"
    t.bigint "latest_handwriting_photo_id"
    t.bigint "latest_handwriting_media_asset_id"
    t.date "latest_handwriting_date"
    t.text "ai_summary"
    t.text "ai_advice"
    t.string "ai_fallback_reason", limit: 30
    t.string "ai_fallback_message", limit: 200
    t.boolean "used_standard_template", default: false, null: false
    t.bigint "operator_user_id"
    t.bigint "sent_by_user_id"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "period_type", "status"], name: "idx_growth_reports_campus_period_status"
    t.index ["campus_id"], name: "index_growth_reports_on_campus_id"
    t.index ["early_handwriting_media_asset_id"], name: "index_growth_reports_on_early_handwriting_media_asset_id"
    t.index ["early_handwriting_photo_id"], name: "index_growth_reports_on_early_handwriting_photo_id"
    t.index ["latest_handwriting_media_asset_id"], name: "index_growth_reports_on_latest_handwriting_media_asset_id"
    t.index ["latest_handwriting_photo_id"], name: "index_growth_reports_on_latest_handwriting_photo_id"
    t.index ["operator_user_id"], name: "index_growth_reports_on_operator_user_id"
    t.index ["sent_by_user_id"], name: "index_growth_reports_on_sent_by_user_id"
    t.index ["student_id", "period_type", "period_start_on", "period_end_on"], name: "idx_growth_reports_unique_student_period", unique: true
    t.index ["student_id", "status", "period_end_on"], name: "idx_growth_reports_student_status_end"
    t.index ["student_id"], name: "index_growth_reports_on_student_id"
  end

  create_table "guest_diagnoses", force: :cascade do |t|
    t.bigint "guest_lead_id", null: false
    t.bigint "user_id", null: false
    t.string "phone_number", null: false
    t.bigint "media_asset_id", null: false
    t.bigint "referrer_parent_user_id"
    t.bigint "referrer_student_id"
    t.bigint "referrer_campus_id"
    t.string "status", default: "queued", null: false
    t.integer "child_grade"
    t.string "subject"
    t.jsonb "weak_knowledge_points", default: [], null: false
    t.text "mistake_summary"
    t.text "cause_analysis"
    t.text "home_guidance"
    t.string "error_code"
    t.string "error_message"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["guest_lead_id", "created_at"], name: "index_guest_diagnoses_on_guest_lead_id_and_created_at"
    t.index ["guest_lead_id"], name: "index_guest_diagnoses_on_guest_lead_id"
    t.index ["media_asset_id"], name: "index_guest_diagnoses_on_media_asset_id"
    t.index ["phone_number"], name: "index_guest_diagnoses_on_phone_number"
    t.index ["referrer_campus_id"], name: "index_guest_diagnoses_on_referrer_campus_id"
    t.index ["referrer_parent_user_id"], name: "index_guest_diagnoses_on_referrer_parent_user_id"
    t.index ["referrer_student_id"], name: "index_guest_diagnoses_on_referrer_student_id"
    t.index ["user_id"], name: "index_guest_diagnoses_on_user_id"
  end

  create_table "guest_leads", force: :cascade do |t|
    t.string "phone_number", null: false
    t.bigint "user_id"
    t.bigint "referrer_parent_user_id"
    t.bigint "referrer_student_id"
    t.bigint "referrer_campus_id"
    t.string "referrer_relation_label"
    t.string "referral_code"
    t.datetime "first_referred_at"
    t.integer "diagnosis_used_count", default: 0, null: false
    t.integer "diagnosis_quota_limit", default: 2, null: false
    t.integer "latest_grade"
    t.string "latest_subject"
    t.string "latest_weak_points_summary"
    t.datetime "last_diagnosed_at"
    t.datetime "authorized_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["authorized_at"], name: "index_guest_leads_on_authorized_at"
    t.index ["last_diagnosed_at"], name: "index_guest_leads_on_last_diagnosed_at"
    t.index ["phone_number"], name: "index_guest_leads_on_phone_number", unique: true
    t.index ["referrer_campus_id"], name: "index_guest_leads_on_referrer_campus_id"
    t.index ["referrer_parent_user_id"], name: "index_guest_leads_on_referrer_parent_user_id"
    t.index ["referrer_student_id"], name: "index_guest_leads_on_referrer_student_id"
    t.index ["user_id"], name: "index_guest_leads_on_user_id"
  end

  create_table "habit_point_ledgers", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "daily_report_id"
    t.string "entry_type", limit: 30, null: false
    t.integer "points_delta", null: false
    t.integer "balance_after", null: false
    t.string "title", limit: 140, null: false
    t.jsonb "awarded_rules_snapshot", default: [], null: false
    t.string "reward_name", limit: 80
    t.bigint "operator_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "entry_type"], name: "idx_habit_point_ledgers_campus_type"
    t.index ["campus_id"], name: "index_habit_point_ledgers_on_campus_id"
    t.index ["daily_report_id"], name: "idx_habit_point_ledgers_unique_daily_report", unique: true, where: "((daily_report_id IS NOT NULL) AND ((entry_type)::text = 'daily_report_award'::text))"
    t.index ["daily_report_id"], name: "index_habit_point_ledgers_on_daily_report_id"
    t.index ["operator_user_id"], name: "index_habit_point_ledgers_on_operator_user_id"
    t.index ["student_id", "created_at", "id"], name: "idx_habit_point_ledgers_student_time"
    t.index ["student_id"], name: "index_habit_point_ledgers_on_student_id"
  end

  create_table "habit_point_rules", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.string "label", limit: 40, null: false
    t.integer "points", null: false
    t.boolean "active", default: true, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "active", "position", "id"], name: "idx_habit_point_rules_campus_order"
    t.index ["campus_id", "label"], name: "idx_habit_point_rules_campus_label", unique: true
    t.index ["campus_id"], name: "index_habit_point_rules_on_campus_id"
  end

  create_table "homework_items", force: :cascade do |t|
    t.bigint "school_homework_list_id", null: false
    t.string "subject", limit: 30, null: false
    t.string "title", limit: 200, null: false
    t.integer "estimated_minutes", default: 20, null: false
    t.integer "position", default: 0, null: false
    t.string "source", default: "manual", null: false
    t.bigint "created_by_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_user_id"], name: "index_homework_items_on_created_by_user_id"
    t.index ["school_homework_list_id", "position", "id"], name: "idx_homework_items_list_order"
    t.index ["school_homework_list_id"], name: "index_homework_items_on_school_homework_list_id"
  end

  create_table "honor_badges", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.string "name", limit: 40, null: false
    t.string "icon_key", limit: 30, default: "award", null: false
    t.integer "required_total_points", null: false
    t.string "description", limit: 120, default: "", null: false
    t.boolean "active", default: true, null: false
    t.integer "position", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "active", "required_total_points", "id"], name: "idx_honor_badges_campus_threshold"
    t.index ["campus_id", "name"], name: "idx_honor_badges_campus_name", unique: true
    t.index ["campus_id"], name: "index_honor_badges_on_campus_id"
  end

  create_table "leave_requests", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "requested_by_user_id", null: false
    t.bigint "cancelled_by_user_id"
    t.date "attendance_date", null: false
    t.string "reason", limit: 200, null: false
    t.string "status", limit: 20, default: "active", null: false
    t.datetime "cancelled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["cancelled_by_user_id"], name: "index_leave_requests_on_cancelled_by_user_id"
    t.index ["requested_by_user_id"], name: "index_leave_requests_on_requested_by_user_id"
    t.index ["student_id", "attendance_date", "status"], name: "index_leave_requests_on_student_date_status"
    t.index ["student_id", "attendance_date"], name: "index_leave_requests_unique_active_per_student_date", unique: true, where: "((status)::text = 'active'::text)"
    t.index ["student_id"], name: "index_leave_requests_on_student_id"
  end

  create_table "manager_campus_assignments", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "campus_id", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id"], name: "index_manager_campus_assignments_on_campus_id"
    t.index ["user_id", "active"], name: "idx_manager_campus_assignments_user_active"
    t.index ["user_id", "campus_id"], name: "index_manager_campus_assignments_on_user_id_and_campus_id", unique: true
    t.index ["user_id"], name: "index_manager_campus_assignments_on_user_id"
  end

  create_table "media_assets", force: :cascade do |t|
    t.bigint "uploaded_by_id", null: false
    t.bigint "owner_user_id", null: false
    t.string "category", default: "general", null: false
    t.string "moderation_status", default: "approved", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "student_id"
    t.bigint "campus_id"
    t.index ["campus_id"], name: "index_media_assets_on_campus_id"
    t.index ["owner_user_id"], name: "index_media_assets_on_owner_user_id"
    t.index ["student_id"], name: "index_media_assets_on_student_id"
    t.index ["uploaded_by_id"], name: "index_media_assets_on_uploaded_by_id"
  end

  create_table "mistake_extractions", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "media_asset_id", null: false
    t.bigint "daily_report_id"
    t.bigint "daily_report_photo_id"
    t.date "recorded_date", null: false
    t.string "status", limit: 24, default: "queued", null: false
    t.integer "extracted_count", default: 0, null: false
    t.string "error_code", limit: 40
    t.string "error_message", limit: 200
    t.bigint "requested_by_user_id", null: false
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "status"], name: "idx_mistake_extractions_campus_status"
    t.index ["campus_id"], name: "index_mistake_extractions_on_campus_id"
    t.index ["daily_report_id"], name: "index_mistake_extractions_on_daily_report_id"
    t.index ["daily_report_photo_id"], name: "idx_mistake_extractions_unique_dr_photo", unique: true, where: "(daily_report_photo_id IS NOT NULL)"
    t.index ["daily_report_photo_id"], name: "index_mistake_extractions_on_daily_report_photo_id"
    t.index ["media_asset_id"], name: "index_mistake_extractions_on_media_asset_id"
    t.index ["requested_by_user_id"], name: "index_mistake_extractions_on_requested_by_user_id"
    t.index ["student_id", "created_at"], name: "idx_mistake_extractions_student_created"
    t.index ["student_id"], name: "index_mistake_extractions_on_student_id"
  end

  create_table "mistake_guide_cards", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "mistake_record_id", null: false
    t.string "status", limit: 24, default: "queued", null: false
    t.string "prompt_version", limit: 24, default: "v1", null: false
    t.string "content_hash", limit: 64
    t.boolean "cache_hit", default: false, null: false
    t.string "fallback_reason", limit: 64
    t.string "trigger_source", limit: 32, default: "manual", null: false
    t.text "step1_focus", default: "", null: false
    t.text "step2_hint", default: "", null: false
    t.text "step3_mini_check", default: "", null: false
    t.text "folded_answer", default: "", null: false
    t.boolean "answer_default_folded", default: true, null: false
    t.integer "generation_duration_ms"
    t.bigint "created_by_user_id"
    t.bigint "updated_by_user_id"
    t.bigint "approved_by_user_id"
    t.datetime "approved_at"
    t.string "published_via", limit: 32
    t.datetime "generated_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "manually_edited", default: false, null: false
    t.boolean "cache_eligible", default: false, null: false
    t.index ["approved_by_user_id"], name: "index_mistake_guide_cards_on_approved_by_user_id"
    t.index ["campus_id", "student_id", "status"], name: "idx_mistake_guide_cards_campus_student_status"
    t.index ["campus_id"], name: "index_mistake_guide_cards_on_campus_id"
    t.index ["content_hash", "prompt_version", "cache_eligible"], name: "idx_mistake_guide_cards_cache_eligible_lookup"
    t.index ["content_hash", "prompt_version", "status"], name: "idx_mistake_guide_cards_cache_lookup"
    t.index ["created_by_user_id"], name: "index_mistake_guide_cards_on_created_by_user_id"
    t.index ["mistake_record_id"], name: "index_mistake_guide_cards_on_mistake_record_id", unique: true
    t.index ["student_id", "status"], name: "idx_mistake_guide_cards_student_status"
    t.index ["student_id"], name: "index_mistake_guide_cards_on_student_id"
    t.index ["updated_by_user_id"], name: "index_mistake_guide_cards_on_updated_by_user_id"
  end

  create_table "mistake_records", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "daily_report_id"
    t.bigint "daily_report_photo_id"
    t.bigint "mistake_extraction_id"
    t.bigint "source_media_asset_id"
    t.date "recorded_date", null: false
    t.integer "grade", null: false
    t.string "subject", limit: 20, null: false
    t.text "question_summary", null: false
    t.jsonb "knowledge_tags", default: [], null: false
    t.text "cause_diagnosis", null: false
    t.string "status", limit: 30, default: "pending_correction", null: false
    t.datetime "status_updated_at", null: false
    t.bigint "status_updated_by_user_id", null: false
    t.string "source", limit: 20, default: "ai_vision", null: false
    t.bigint "created_by_user_id", null: false
    t.bigint "updated_by_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "review_stage", default: 0, null: false
    t.date "next_review_on"
    t.datetime "last_reviewed_at"
    t.integer "review_retry_count", default: 0, null: false
    t.integer "mastery_evidence_count", default: 0, null: false
    t.index ["campus_id", "review_stage", "next_review_on"], name: "idx_mistake_records_campus_stage_next_review"
    t.index ["campus_id", "status"], name: "idx_mistake_records_campus_status"
    t.index ["campus_id"], name: "index_mistake_records_on_campus_id"
    t.index ["created_by_user_id"], name: "index_mistake_records_on_created_by_user_id"
    t.index ["daily_report_id"], name: "index_mistake_records_on_daily_report_id"
    t.index ["daily_report_photo_id"], name: "index_mistake_records_on_daily_report_photo_id"
    t.index ["knowledge_tags"], name: "idx_mistake_records_knowledge_tags", using: :gin
    t.index ["mistake_extraction_id"], name: "index_mistake_records_on_mistake_extraction_id"
    t.index ["next_review_on"], name: "idx_mistake_records_next_review_on"
    t.index ["source_media_asset_id"], name: "index_mistake_records_on_source_media_asset_id"
    t.index ["status_updated_by_user_id"], name: "index_mistake_records_on_status_updated_by_user_id"
    t.index ["student_id", "recorded_date", "id"], name: "idx_mistake_records_student_date"
    t.index ["student_id", "review_stage", "next_review_on"], name: "idx_mistake_records_student_stage_next_review"
    t.index ["student_id", "subject", "status"], name: "idx_mistake_records_student_sub_status"
    t.index ["student_id"], name: "index_mistake_records_on_student_id"
    t.index ["updated_by_user_id"], name: "index_mistake_records_on_updated_by_user_id"
  end

  create_table "mistake_review_batches", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "practice_sheet_id"
    t.bigint "operator_user_id", null: false
    t.string "idempotency_key", limit: 120, null: false
    t.integer "total_count", default: 0, null: false
    t.integer "passed_count", default: 0, null: false
    t.integer "failed_count", default: 0, null: false
    t.integer "mastered_count", default: 0, null: false
    t.jsonb "summary_payload", default: {}, null: false
    t.datetime "settled_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "settled_at"], name: "idx_mistake_review_batches_campus_settled"
    t.index ["campus_id"], name: "index_mistake_review_batches_on_campus_id"
    t.index ["operator_user_id"], name: "index_mistake_review_batches_on_operator_user_id"
    t.index ["practice_sheet_id", "settled_at"], name: "idx_mistake_review_batches_sheet_settled"
    t.index ["practice_sheet_id"], name: "index_mistake_review_batches_on_practice_sheet_id"
    t.index ["student_id", "idempotency_key"], name: "idx_mistake_review_batches_student_idempotency", unique: true
    t.index ["student_id"], name: "index_mistake_review_batches_on_student_id"
  end

  create_table "mistake_review_events", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "mistake_record_id", null: false
    t.bigint "mistake_review_batch_id"
    t.bigint "practice_sheet_id"
    t.bigint "operator_user_id", null: false
    t.integer "stage_before", null: false
    t.integer "stage_after", null: false
    t.string "status_before", limit: 32, null: false
    t.string "status_after", limit: 32, null: false
    t.string "outcome", limit: 16, null: false
    t.string "source", limit: 32, null: false
    t.datetime "recorded_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "recorded_at"], name: "idx_mistake_review_events_campus_recorded"
    t.index ["campus_id"], name: "index_mistake_review_events_on_campus_id"
    t.index ["mistake_record_id", "recorded_at"], name: "idx_mistake_review_events_mistake_recorded"
    t.index ["mistake_record_id"], name: "index_mistake_review_events_on_mistake_record_id"
    t.index ["mistake_review_batch_id"], name: "index_mistake_review_events_on_mistake_review_batch_id"
    t.index ["operator_user_id"], name: "index_mistake_review_events_on_operator_user_id"
    t.index ["practice_sheet_id"], name: "index_mistake_review_events_on_practice_sheet_id"
    t.index ["student_id", "recorded_at"], name: "idx_mistake_review_events_student_recorded"
    t.index ["student_id"], name: "index_mistake_review_events_on_student_id"
  end

  create_table "parent_binding_invitations", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "issued_by_user_id", null: false
    t.string "invitation_type", null: false
    t.string "token", null: false
    t.datetime "expires_at", null: false
    t.integer "max_uses", default: 1, null: false
    t.integer "used_count", default: 0, null: false
    t.datetime "used_at"
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["issued_by_user_id"], name: "index_parent_binding_invitations_on_issued_by_user_id"
    t.index ["student_id"], name: "index_parent_binding_invitations_on_student_id"
    t.index ["token"], name: "index_parent_binding_invitations_on_token", unique: true
  end

  create_table "parent_student_bindings", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "user_id", null: false
    t.string "relation_label", null: false
    t.boolean "is_primary", default: false, null: false
    t.bigint "invited_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["invited_by_user_id"], name: "index_parent_student_bindings_on_invited_by_user_id"
    t.index ["student_id", "user_id"], name: "index_parent_student_bindings_on_student_id_and_user_id", unique: true
    t.index ["student_id"], name: "index_parent_bindings_single_primary_per_student", unique: true, where: "(is_primary = true)"
    t.index ["student_id"], name: "index_parent_student_bindings_on_student_id"
    t.index ["user_id"], name: "index_parent_student_bindings_on_user_id"
  end

  create_table "practice_sheets", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "created_by_user_id", null: false
    t.string "title", limit: 120, null: false
    t.date "practice_date", null: false
    t.integer "question_count", default: 6, null: false
    t.string "status", limit: 24, default: "queued", null: false
    t.jsonb "source_mistake_ids", default: [], null: false
    t.jsonb "questions", default: [], null: false
    t.bigint "pdf_media_asset_id"
    t.string "error_code", limit: 40
    t.string "error_message", limit: 200
    t.datetime "completed_at"
    t.datetime "mastered_at"
    t.bigint "mastered_by_user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.datetime "published_at"
    t.bigint "published_by_user_id"
    t.index ["campus_id", "status"], name: "idx_practice_sheets_campus_status"
    t.index ["campus_id"], name: "index_practice_sheets_on_campus_id"
    t.index ["created_by_user_id"], name: "index_practice_sheets_on_created_by_user_id"
    t.index ["mastered_by_user_id"], name: "index_practice_sheets_on_mastered_by_user_id"
    t.index ["pdf_media_asset_id"], name: "index_practice_sheets_on_pdf_media_asset_id"
    t.index ["published_by_user_id"], name: "index_practice_sheets_on_published_by_user_id"
    t.index ["student_id", "created_at"], name: "idx_practice_sheets_student_created"
    t.index ["student_id"], name: "index_practice_sheets_on_student_id"
  end

  create_table "school_classes", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.string "school_name", null: false
    t.integer "grade", null: false
    t.integer "class_number", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "school_name", "grade", "class_number"], name: "index_school_classes_uniqueness", unique: true
    t.index ["campus_id"], name: "index_school_classes_on_campus_id"
  end

  create_table "school_homework_lists", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "school_class_id", null: false
    t.date "homework_date", null: false
    t.bigint "source_media_asset_id"
    t.bigint "created_by_user_id", null: false
    t.bigint "updated_by_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "homework_date"], name: "idx_school_homework_lists_campus_date"
    t.index ["campus_id"], name: "index_school_homework_lists_on_campus_id"
    t.index ["created_by_user_id"], name: "index_school_homework_lists_on_created_by_user_id"
    t.index ["school_class_id", "homework_date"], name: "idx_school_homework_lists_class_date", unique: true
    t.index ["school_class_id"], name: "index_school_homework_lists_on_school_class_id"
    t.index ["source_media_asset_id"], name: "index_school_homework_lists_on_source_media_asset_id"
    t.index ["updated_by_user_id"], name: "index_school_homework_lists_on_updated_by_user_id"
  end

  create_table "student_badges", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "honor_badge_id"
    t.string "badge_name_snapshot", limit: 40, null: false
    t.string "badge_icon_key_snapshot", limit: 30, default: "award", null: false
    t.integer "required_total_points_snapshot", null: false
    t.integer "earned_total_points_at_unlock", null: false
    t.date "unlocked_on", null: false
    t.datetime "unlocked_at", null: false
    t.bigint "source_ledger_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id"], name: "index_student_badges_on_campus_id"
    t.index ["honor_badge_id"], name: "index_student_badges_on_honor_badge_id"
    t.index ["source_ledger_id"], name: "index_student_badges_on_source_ledger_id"
    t.index ["student_id", "honor_badge_id"], name: "idx_student_badges_unique_student_badge", unique: true, where: "(honor_badge_id IS NOT NULL)"
    t.index ["student_id", "unlocked_on", "id"], name: "idx_student_badges_student_date"
    t.index ["student_id"], name: "index_student_badges_on_student_id"
  end

  create_table "student_campus_transfers", force: :cascade do |t|
    t.bigint "student_id", null: false
    t.bigint "from_campus_id", null: false
    t.bigint "to_campus_id", null: false
    t.bigint "from_school_class_id", null: false
    t.bigint "to_school_class_id", null: false
    t.bigint "from_care_group_id", null: false
    t.bigint "to_care_group_id", null: false
    t.bigint "transferred_by_user_id", null: false
    t.string "reason", limit: 200, default: "", null: false
    t.jsonb "migrated_counts", default: {}, null: false
    t.datetime "transferred_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["from_campus_id"], name: "index_student_campus_transfers_on_from_campus_id"
    t.index ["from_care_group_id"], name: "index_student_campus_transfers_on_from_care_group_id"
    t.index ["from_school_class_id"], name: "index_student_campus_transfers_on_from_school_class_id"
    t.index ["student_id", "transferred_at"], name: "idx_student_campus_transfers_student_time"
    t.index ["student_id"], name: "index_student_campus_transfers_on_student_id"
    t.index ["to_campus_id"], name: "index_student_campus_transfers_on_to_campus_id"
    t.index ["to_care_group_id"], name: "index_student_campus_transfers_on_to_care_group_id"
    t.index ["to_school_class_id"], name: "index_student_campus_transfers_on_to_school_class_id"
    t.index ["transferred_by_user_id"], name: "index_student_campus_transfers_on_transferred_by_user_id"
  end

  create_table "student_homework_tasks", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.date "homework_date", null: false
    t.bigint "homework_item_id"
    t.string "task_kind", limit: 20, default: "shared", null: false
    t.string "subject", limit: 30, null: false
    t.string "title", limit: 200, null: false
    t.integer "estimated_minutes", default: 20, null: false
    t.string "status", limit: 20, default: "not_started", null: false
    t.boolean "exempt", default: false, null: false
    t.integer "duration_minutes", default: 0, null: false
    t.datetime "timer_started_at"
    t.integer "position", default: 0, null: false
    t.bigint "created_by_user_id", null: false
    t.bigint "updated_by_user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "homework_date"], name: "idx_student_hw_tasks_campus_date"
    t.index ["campus_id"], name: "index_student_homework_tasks_on_campus_id"
    t.index ["created_by_user_id"], name: "index_student_homework_tasks_on_created_by_user_id"
    t.index ["homework_item_id"], name: "index_student_homework_tasks_on_homework_item_id"
    t.index ["student_id", "homework_date", "homework_item_id"], name: "idx_student_hw_tasks_unique_shared", unique: true, where: "(homework_item_id IS NOT NULL)"
    t.index ["student_id", "homework_date"], name: "idx_student_hw_tasks_student_date"
    t.index ["student_id"], name: "index_student_homework_tasks_on_student_id"
    t.index ["updated_by_user_id"], name: "index_student_homework_tasks_on_updated_by_user_id"
  end

  create_table "student_knowledge_snapshots", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.string "subject", limit: 16, null: false
    t.string "knowledge_code", limit: 80, null: false
    t.string "knowledge_label", limit: 64, null: false
    t.integer "total_mistakes_count", default: 0, null: false
    t.integer "review_pass_count", default: 0, null: false
    t.integer "review_fail_count", default: 0, null: false
    t.decimal "mastery_score", precision: 5, scale: 2, default: "0.0", null: false
    t.jsonb "evidence_event_ids", default: [], null: false
    t.jsonb "evidence_mistake_ids", default: [], null: false
    t.datetime "last_evaluated_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "student_id"], name: "idx_student_knowledge_snapshots_campus_student"
    t.index ["campus_id"], name: "index_student_knowledge_snapshots_on_campus_id"
    t.index ["student_id", "mastery_score"], name: "idx_student_knowledge_snapshots_student_mastery"
    t.index ["student_id", "subject", "knowledge_code"], name: "idx_student_knowledge_snapshots_unique", unique: true
    t.index ["student_id"], name: "index_student_knowledge_snapshots_on_student_id"
  end

  create_table "student_profile_feedbacks", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "student_tutoring_profile_id", null: false
    t.bigint "submitted_by_user_id", null: false
    t.string "insight_key", limit: 80, null: false
    t.string "insight_snapshot", limit: 300, default: "", null: false
    t.string "feedback_type", limit: 32, default: "inaccurate", null: false
    t.text "correction_note", null: false
    t.integer "ai_version_at_feedback", default: 0, null: false
    t.datetime "recorded_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id"], name: "index_student_profile_feedbacks_on_campus_id"
    t.index ["student_id", "recorded_at"], name: "idx_profile_feedbacks_student_recorded"
    t.index ["student_id"], name: "index_student_profile_feedbacks_on_student_id"
    t.index ["student_tutoring_profile_id", "insight_key"], name: "idx_profile_feedbacks_profile_insight"
    t.index ["student_tutoring_profile_id"], name: "index_student_profile_feedbacks_on_student_tutoring_profile_id"
    t.index ["submitted_by_user_id"], name: "index_student_profile_feedbacks_on_submitted_by_user_id"
  end

  create_table "student_tutoring_profile_revisions", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.bigint "student_tutoring_profile_id", null: false
    t.bigint "editor_user_id", null: false
    t.integer "lock_version_before", null: false
    t.integer "lock_version_after", null: false
    t.text "previous_notes", default: "", null: false
    t.text "new_notes", default: "", null: false
    t.string "change_reason", limit: 120
    t.datetime "recorded_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id"], name: "index_student_tutoring_profile_revisions_on_campus_id"
    t.index ["editor_user_id"], name: "index_student_tutoring_profile_revisions_on_editor_user_id"
    t.index ["student_id", "recorded_at"], name: "idx_profile_revisions_student_recorded"
    t.index ["student_id"], name: "index_student_tutoring_profile_revisions_on_student_id"
    t.index ["student_tutoring_profile_id", "recorded_at"], name: "idx_profile_revisions_profile_recorded"
    t.index ["student_tutoring_profile_id"], name: "idx_on_student_tutoring_profile_id_87dc23cb2e"
  end

  create_table "student_tutoring_profiles", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "student_id", null: false
    t.text "manual_notes", default: "", null: false
    t.integer "manual_lock_version", default: 0, null: false
    t.bigint "manual_updated_by_user_id"
    t.datetime "manual_updated_at"
    t.jsonb "ai_summary", default: {}, null: false
    t.jsonb "ai_evidence_refs", default: [], null: false
    t.integer "ai_version", default: 0, null: false
    t.datetime "ai_refreshed_at"
    t.datetime "frozen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "student_id"], name: "idx_student_tutoring_profiles_campus_student"
    t.index ["campus_id"], name: "index_student_tutoring_profiles_on_campus_id"
    t.index ["manual_updated_by_user_id"], name: "index_student_tutoring_profiles_on_manual_updated_by_user_id"
    t.index ["student_id"], name: "index_student_tutoring_profiles_on_student_id", unique: true
  end

  create_table "students", force: :cascade do |t|
    t.bigint "campus_id", null: false
    t.bigint "school_class_id", null: false
    t.bigint "care_group_id", null: false
    t.string "full_name", null: false
    t.string "nickname", null: false
    t.integer "grade", null: false
    t.date "care_expires_on", null: false
    t.string "lifecycle_status", default: "in_care", null: false
    t.datetime "archived_at"
    t.integer "habit_points_balance", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "habit_points_total_earned", default: 0, null: false
    t.index ["campus_id", "lifecycle_status"], name: "index_students_on_campus_id_and_lifecycle_status"
    t.index ["campus_id"], name: "index_students_on_campus_id"
    t.index ["care_expires_on"], name: "index_students_on_care_expires_on"
    t.index ["care_group_id", "lifecycle_status"], name: "index_students_on_care_group_id_and_lifecycle_status"
    t.index ["care_group_id"], name: "index_students_on_care_group_id"
    t.index ["school_class_id"], name: "index_students_on_school_class_id"
  end

  create_table "trial_passes", force: :cascade do |t|
    t.bigint "guest_lead_id", null: false
    t.bigint "user_id", null: false
    t.string "phone_number", limit: 20, null: false
    t.bigint "campus_id", null: false
    t.string "code", limit: 20, null: false
    t.string "child_nickname", limit: 20, null: false
    t.string "child_nickname_normalized", limit: 20, null: false
    t.string "school_name", limit: 40, null: false
    t.integer "grade", null: false
    t.date "planned_visit_date", null: false
    t.string "status", limit: 20, default: "issued", null: false
    t.bigint "referrer_parent_user_id"
    t.bigint "referrer_student_id"
    t.bigint "referrer_campus_id"
    t.string "referrer_relation_label", limit: 20
    t.string "referral_code", limit: 32
    t.datetime "redeemed_at"
    t.bigint "redeemed_by_user_id"
    t.datetime "converted_at"
    t.bigint "converted_by_user_id"
    t.integer "reward_extend_days", default: 0, null: false
    t.integer "reward_habit_points", default: 0, null: false
    t.string "reward_note", limit: 160
    t.date "reward_student_expires_on_after"
    t.bigint "reward_habit_point_ledger_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id"], name: "index_trial_passes_on_campus_id"
    t.index ["code"], name: "index_trial_passes_on_code", unique: true
    t.index ["converted_by_user_id"], name: "index_trial_passes_on_converted_by_user_id"
    t.index ["guest_lead_id"], name: "index_trial_passes_on_guest_lead_id"
    t.index ["phone_number", "child_nickname_normalized"], name: "index_trial_passes_unique_active_per_phone_and_child", unique: true, where: "((status)::text = 'issued'::text)"
    t.index ["redeemed_by_user_id"], name: "index_trial_passes_on_redeemed_by_user_id"
    t.index ["referrer_campus_id"], name: "index_trial_passes_on_referrer_campus_id"
    t.index ["referrer_parent_user_id", "referrer_student_id", "created_at"], name: "index_trial_passes_on_referrer_and_created_at"
    t.index ["referrer_parent_user_id"], name: "index_trial_passes_on_referrer_parent_user_id"
    t.index ["referrer_student_id"], name: "index_trial_passes_on_referrer_student_id"
    t.index ["reward_habit_point_ledger_id"], name: "index_trial_passes_on_reward_habit_point_ledger_id"
    t.index ["status", "planned_visit_date"], name: "index_trial_passes_on_status_and_planned_visit_date"
    t.index ["user_id"], name: "index_trial_passes_on_user_id"
  end

  create_table "tutor_assignments", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "campus_id", null: false
    t.bigint "care_group_id"
    t.string "tutor_name", null: false
    t.string "phone_number", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campus_id", "phone_number"], name: "index_tutor_assignments_on_campus_id_and_phone_number", unique: true
    t.index ["campus_id"], name: "index_tutor_assignments_on_campus_id"
    t.index ["care_group_id"], name: "index_tutor_assignments_on_care_group_id"
    t.index ["phone_number"], name: "index_tutor_assignments_on_phone_number"
    t.index ["user_id"], name: "index_tutor_assignments_on_user_id"
  end

  create_table "user_roles", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "role", null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "role"], name: "index_user_roles_on_user_id_and_role", unique: true
    t.index ["user_id"], name: "index_user_roles_on_user_id"
  end

  create_table "user_sessions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "token_digest", null: false
    t.string "active_role", null: false
    t.datetime "expires_at", null: false
    t.datetime "revoked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["token_digest"], name: "index_user_sessions_on_token_digest", unique: true
    t.index ["user_id"], name: "index_user_sessions_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "phone_number", null: false
    t.string "wechat_openid"
    t.string "wechat_unionid"
    t.string "display_name", default: "", null: false
    t.string "active_role", default: "guest", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "wechat_service_openid"
    t.index ["phone_number"], name: "index_users_on_phone_number", unique: true
    t.index ["wechat_openid"], name: "index_users_on_wechat_openid", unique: true, where: "(wechat_openid IS NOT NULL)"
    t.index ["wechat_service_openid"], name: "index_users_on_wechat_service_openid"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "attendance_records", "campuses"
  add_foreign_key "attendance_records", "care_groups"
  add_foreign_key "attendance_records", "students"
  add_foreign_key "attendance_records", "users", column: "arrived_by_user_id"
  add_foreign_key "attendance_records", "users", column: "departed_by_user_id"
  add_foreign_key "attendance_records", "users", column: "operator_user_id"
  add_foreign_key "care_groups", "campuses"
  add_foreign_key "care_groups", "users", column: "lead_tutor_user_id"
  add_foreign_key "daily_report_photos", "daily_reports"
  add_foreign_key "daily_report_photos", "media_assets"
  add_foreign_key "daily_reports", "campuses"
  add_foreign_key "daily_reports", "care_groups"
  add_foreign_key "daily_reports", "media_assets", column: "voice_media_asset_id"
  add_foreign_key "daily_reports", "students"
  add_foreign_key "daily_reports", "users", column: "first_read_by_user_id"
  add_foreign_key "daily_reports", "users", column: "next_day_note_acknowledged_by_user_id"
  add_foreign_key "daily_reports", "users", column: "next_day_note_by_user_id"
  add_foreign_key "daily_reports", "users", column: "operator_user_id"
  add_foreign_key "daily_reports", "users", column: "parent_reacted_by_user_id"
  add_foreign_key "daily_reports", "users", column: "sent_by_user_id"
  add_foreign_key "growth_reports", "campuses"
  add_foreign_key "growth_reports", "daily_report_photos", column: "early_handwriting_photo_id", on_delete: :nullify
  add_foreign_key "growth_reports", "daily_report_photos", column: "latest_handwriting_photo_id", on_delete: :nullify
  add_foreign_key "growth_reports", "media_assets", column: "early_handwriting_media_asset_id", on_delete: :nullify
  add_foreign_key "growth_reports", "media_assets", column: "latest_handwriting_media_asset_id", on_delete: :nullify
  add_foreign_key "growth_reports", "students"
  add_foreign_key "growth_reports", "users", column: "operator_user_id"
  add_foreign_key "growth_reports", "users", column: "sent_by_user_id"
  add_foreign_key "guest_diagnoses", "campuses", column: "referrer_campus_id"
  add_foreign_key "guest_diagnoses", "guest_leads"
  add_foreign_key "guest_diagnoses", "media_assets"
  add_foreign_key "guest_diagnoses", "students", column: "referrer_student_id"
  add_foreign_key "guest_diagnoses", "users"
  add_foreign_key "guest_diagnoses", "users", column: "referrer_parent_user_id"
  add_foreign_key "guest_leads", "campuses", column: "referrer_campus_id"
  add_foreign_key "guest_leads", "students", column: "referrer_student_id"
  add_foreign_key "guest_leads", "users"
  add_foreign_key "guest_leads", "users", column: "referrer_parent_user_id"
  add_foreign_key "habit_point_ledgers", "campuses"
  add_foreign_key "habit_point_ledgers", "daily_reports", on_delete: :nullify
  add_foreign_key "habit_point_ledgers", "students"
  add_foreign_key "habit_point_ledgers", "users", column: "operator_user_id"
  add_foreign_key "habit_point_rules", "campuses"
  add_foreign_key "homework_items", "school_homework_lists"
  add_foreign_key "homework_items", "users", column: "created_by_user_id"
  add_foreign_key "honor_badges", "campuses"
  add_foreign_key "leave_requests", "students"
  add_foreign_key "leave_requests", "users", column: "cancelled_by_user_id"
  add_foreign_key "leave_requests", "users", column: "requested_by_user_id"
  add_foreign_key "manager_campus_assignments", "campuses"
  add_foreign_key "manager_campus_assignments", "users"
  add_foreign_key "media_assets", "campuses"
  add_foreign_key "media_assets", "students"
  add_foreign_key "media_assets", "users", column: "owner_user_id"
  add_foreign_key "media_assets", "users", column: "uploaded_by_id"
  add_foreign_key "mistake_extractions", "campuses"
  add_foreign_key "mistake_extractions", "daily_report_photos", on_delete: :nullify
  add_foreign_key "mistake_extractions", "daily_reports", on_delete: :nullify
  add_foreign_key "mistake_extractions", "media_assets"
  add_foreign_key "mistake_extractions", "students"
  add_foreign_key "mistake_extractions", "users", column: "requested_by_user_id"
  add_foreign_key "mistake_guide_cards", "campuses"
  add_foreign_key "mistake_guide_cards", "mistake_records"
  add_foreign_key "mistake_guide_cards", "students"
  add_foreign_key "mistake_guide_cards", "users", column: "approved_by_user_id"
  add_foreign_key "mistake_guide_cards", "users", column: "created_by_user_id"
  add_foreign_key "mistake_guide_cards", "users", column: "updated_by_user_id"
  add_foreign_key "mistake_records", "campuses"
  add_foreign_key "mistake_records", "daily_report_photos", on_delete: :nullify
  add_foreign_key "mistake_records", "daily_reports", on_delete: :nullify
  add_foreign_key "mistake_records", "media_assets", column: "source_media_asset_id", on_delete: :nullify
  add_foreign_key "mistake_records", "mistake_extractions", on_delete: :nullify
  add_foreign_key "mistake_records", "students"
  add_foreign_key "mistake_records", "users", column: "created_by_user_id"
  add_foreign_key "mistake_records", "users", column: "status_updated_by_user_id"
  add_foreign_key "mistake_records", "users", column: "updated_by_user_id"
  add_foreign_key "mistake_review_batches", "campuses"
  add_foreign_key "mistake_review_batches", "practice_sheets"
  add_foreign_key "mistake_review_batches", "students"
  add_foreign_key "mistake_review_batches", "users", column: "operator_user_id"
  add_foreign_key "mistake_review_events", "campuses"
  add_foreign_key "mistake_review_events", "mistake_records"
  add_foreign_key "mistake_review_events", "mistake_review_batches"
  add_foreign_key "mistake_review_events", "practice_sheets"
  add_foreign_key "mistake_review_events", "students"
  add_foreign_key "mistake_review_events", "users", column: "operator_user_id"
  add_foreign_key "parent_binding_invitations", "students"
  add_foreign_key "parent_binding_invitations", "users", column: "issued_by_user_id"
  add_foreign_key "parent_student_bindings", "students"
  add_foreign_key "parent_student_bindings", "users"
  add_foreign_key "parent_student_bindings", "users", column: "invited_by_user_id"
  add_foreign_key "practice_sheets", "campuses"
  add_foreign_key "practice_sheets", "media_assets", column: "pdf_media_asset_id", on_delete: :nullify
  add_foreign_key "practice_sheets", "students"
  add_foreign_key "practice_sheets", "users", column: "created_by_user_id"
  add_foreign_key "practice_sheets", "users", column: "mastered_by_user_id"
  add_foreign_key "practice_sheets", "users", column: "published_by_user_id"
  add_foreign_key "school_classes", "campuses"
  add_foreign_key "school_homework_lists", "campuses"
  add_foreign_key "school_homework_lists", "media_assets", column: "source_media_asset_id"
  add_foreign_key "school_homework_lists", "school_classes"
  add_foreign_key "school_homework_lists", "users", column: "created_by_user_id"
  add_foreign_key "school_homework_lists", "users", column: "updated_by_user_id"
  add_foreign_key "student_badges", "campuses"
  add_foreign_key "student_badges", "habit_point_ledgers", column: "source_ledger_id", on_delete: :nullify
  add_foreign_key "student_badges", "honor_badges", on_delete: :nullify
  add_foreign_key "student_badges", "students"
  add_foreign_key "student_campus_transfers", "campuses", column: "from_campus_id"
  add_foreign_key "student_campus_transfers", "campuses", column: "to_campus_id"
  add_foreign_key "student_campus_transfers", "care_groups", column: "from_care_group_id"
  add_foreign_key "student_campus_transfers", "care_groups", column: "to_care_group_id"
  add_foreign_key "student_campus_transfers", "school_classes", column: "from_school_class_id"
  add_foreign_key "student_campus_transfers", "school_classes", column: "to_school_class_id"
  add_foreign_key "student_campus_transfers", "students"
  add_foreign_key "student_campus_transfers", "users", column: "transferred_by_user_id"
  add_foreign_key "student_homework_tasks", "campuses"
  add_foreign_key "student_homework_tasks", "homework_items"
  add_foreign_key "student_homework_tasks", "students"
  add_foreign_key "student_homework_tasks", "users", column: "created_by_user_id"
  add_foreign_key "student_homework_tasks", "users", column: "updated_by_user_id"
  add_foreign_key "student_knowledge_snapshots", "campuses"
  add_foreign_key "student_knowledge_snapshots", "students"
  add_foreign_key "student_profile_feedbacks", "campuses"
  add_foreign_key "student_profile_feedbacks", "student_tutoring_profiles"
  add_foreign_key "student_profile_feedbacks", "students"
  add_foreign_key "student_profile_feedbacks", "users", column: "submitted_by_user_id"
  add_foreign_key "student_tutoring_profile_revisions", "campuses"
  add_foreign_key "student_tutoring_profile_revisions", "student_tutoring_profiles"
  add_foreign_key "student_tutoring_profile_revisions", "students"
  add_foreign_key "student_tutoring_profile_revisions", "users", column: "editor_user_id"
  add_foreign_key "student_tutoring_profiles", "campuses"
  add_foreign_key "student_tutoring_profiles", "students"
  add_foreign_key "student_tutoring_profiles", "users", column: "manual_updated_by_user_id"
  add_foreign_key "students", "campuses"
  add_foreign_key "students", "care_groups"
  add_foreign_key "students", "school_classes"
  add_foreign_key "trial_passes", "campuses"
  add_foreign_key "trial_passes", "campuses", column: "referrer_campus_id"
  add_foreign_key "trial_passes", "guest_leads"
  add_foreign_key "trial_passes", "habit_point_ledgers", column: "reward_habit_point_ledger_id"
  add_foreign_key "trial_passes", "students", column: "referrer_student_id"
  add_foreign_key "trial_passes", "users"
  add_foreign_key "trial_passes", "users", column: "converted_by_user_id"
  add_foreign_key "trial_passes", "users", column: "redeemed_by_user_id"
  add_foreign_key "trial_passes", "users", column: "referrer_parent_user_id"
  add_foreign_key "tutor_assignments", "campuses"
  add_foreign_key "tutor_assignments", "care_groups"
  add_foreign_key "tutor_assignments", "users"
  add_foreign_key "user_roles", "users"
  add_foreign_key "user_sessions", "users"
end
