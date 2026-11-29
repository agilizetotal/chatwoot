require 'rails_helper'

RSpec.describe 'Kanban follow-ups API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:conversation) do
    create(:conversation, account: account, custom_attributes: { 'follow_up' => 1.day.from_now.utc.iso8601 })
  end

  it 'lists conversations with a follow-up for administrators' do
    get "/api/v1/accounts/#{account.id}/kanban_follow_ups", headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:success)
    expect(response.parsed_body['payload'].pluck('id')).to eq([conversation.display_id])
  end

  it 'hides conversations from inboxes the agent is not a member of' do
    get "/api/v1/accounts/#{account.id}/kanban_follow_ups", headers: agent.create_new_auth_token, as: :json

    expect(response.parsed_body['payload']).to be_empty
  end

  it 'requires authentication' do
    get "/api/v1/accounts/#{account.id}/kanban_follow_ups"

    expect(response).to have_http_status(:unauthorized)
  end
end
