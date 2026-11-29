# Account-wide Kanban board settings (agilizetotal fork). Every member of the
# account reads them; only administrators change them.
class Api::V1::Accounts::KanbanSettingsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?, only: [:update]

  def show
    render json: board_settings.to_h
  end

  def update
    render json: board_settings.update!(permitted_params)
  end

  private

  def board_settings
    Kanban::BoardSettings.new(Current.account)
  end

  def permitted_params
    params.permit(columns: [], stage_messages: {}, stage_limits: {})
  end
end
