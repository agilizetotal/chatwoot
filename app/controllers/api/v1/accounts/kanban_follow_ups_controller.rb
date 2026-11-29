# Follow-up agenda for the Kanban board (agilizetotal fork): open conversations
# with a `follow_up` date, soonest first, limited to what the user may see.
class Api::V1::Accounts::KanbanFollowUpsController < Api::V1::Accounts::BaseController
  LIMIT = 200

  def index
    render json: { payload: conversations.map { |conversation| serialize(conversation) } }
  end

  private

  def conversations
    scope = Current.account.conversations
                   .where.not(status: :resolved)
                   .where("conversations.custom_attributes ->> 'follow_up' IS NOT NULL")
    scope = scope.where(assignee_id: params[:assignee_id]) if params[:assignee_id].present?
    scope = scope.where(inbox_id: params[:inbox_id]) if params[:inbox_id].present?
    Conversations::PermissionFilterService.new(scope, Current.user, Current.account).perform
                                          .includes(:contact, :assignee, :inbox)
                                          .order(Arel.sql("conversations.custom_attributes ->> 'follow_up' ASC"))
                                          .limit(LIMIT)
  end

  def serialize(conversation)
    {
      id: conversation.display_id,
      follow_up: conversation.custom_attributes['follow_up'],
      valor: conversation.custom_attributes['valor'],
      status: conversation.status,
      labels: conversation.cached_label_list_array,
      contact: { name: conversation.contact&.name, thumbnail: conversation.contact&.avatar_url },
      assignee: conversation.assignee && { id: conversation.assignee.id, name: conversation.assignee.name },
      inbox: { id: conversation.inbox_id, name: conversation.inbox&.name }
    }
  end
end
