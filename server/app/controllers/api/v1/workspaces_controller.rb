module Api
  module V1
    # Role-guarded workspace bootstrap endpoints verifying active-perspective authorization
    # across Manager, Tutor, Parent, and Guest perspectives.
    class WorkspacesController < BaseController
      before_action :authenticate_user!

      def manager
        require_active_role!(User::MANAGER)
        return if performed?

        render_workspace(User::MANAGER)
      end

      def tutor
        require_active_role!(User::TUTOR)
        return if performed?

        render_workspace(User::TUTOR)
      end

      def parent
        require_active_role!(User::PARENT)
        return if performed?

        render_workspace(User::PARENT)
      end

      def guest
        require_active_role!(User::GUEST, User::MANAGER, User::TUTOR, User::PARENT)
        return if performed?

        render_workspace(User::GUEST)
      end

      private

      def render_workspace(role)
        nav = Identity::WorkspaceNavigation.for_role(role)
        render json: {
          role: role,
          title: nav[:title],
          pill_label: nav[:pill_label],
          default_tab: nav[:default_tab],
          tabs: nav[:tabs],
          operator: {
            id: current_user.id,
            display_name: current_user.display_label,
            masked_phone: current_user.masked_phone
          }
        }, status: :ok
      end
    end
  end
end
