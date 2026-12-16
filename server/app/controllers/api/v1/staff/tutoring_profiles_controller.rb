module Api
  module V1
    module Staff
      # Staff-only (Tutor within authorized campus / Manager) endpoints for the
      # dual-zone Student Tutoring Profile and L3 -> L2 -> L1 Learning Memory Audit.
      # Parents (including Primary Parent) and Guests are strictly rejected with 403.
      class TutoringProfilesController < Api::V1::Staff::BaseController
        # GET /api/v1/staff/students/:student_id/tutoring_profile
        def show
          payload = Memory::LearningMemoryService.show_profile(
            access: current_access,
            student_id: params[:student_id]
          )
          render json: payload, status: :ok
        end

        # PATCH /api/v1/staff/students/:student_id/tutoring_profile/manual_notes
        def manual_notes
          payload = Memory::LearningMemoryService.update_manual_notes!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            manual_notes: params[:manual_notes],
            expected_lock_version: params[:expected_lock_version],
            change_reason: params[:change_reason]
          )
          render json: payload, status: :ok
        end

        # POST /api/v1/staff/students/:student_id/tutoring_profile/feedbacks
        def create_feedback
          payload = Memory::LearningMemoryService.submit_ai_feedback!(
            access: current_access,
            actor: current_user,
            student_id: params[:student_id],
            insight_key: params[:insight_key],
            correction_note: params[:correction_note],
            feedback_type: params[:feedback_type].presence || StudentProfileFeedback::TYPE_INACCURATE
          )
          render json: payload, status: :created
        end

        # GET /api/v1/staff/students/:student_id/learning_memory_audit
        def audit
          payload = Memory::LearningMemoryService.audit_memory(
            access: current_access,
            student_id: params[:student_id],
            snapshot_id: params[:snapshot_id],
            insight_key: params[:insight_key],
            evidence_type: params[:evidence_type],
            evidence_id: params[:evidence_id]
          )
          render json: payload, status: :ok
        end
      end
    end
  end
end
