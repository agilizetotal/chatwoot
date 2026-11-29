require 'rails_helper'

RSpec.describe 'Kanban settings API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:url) { "/api/v1/accounts/#{account.id}/kanban_settings" }

  describe 'GET /api/v1/accounts/{account.id}/kanban_settings' do
    it 'returns unauthorized for an unauthenticated user' do
      get url
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns empty settings by default' do
      get url, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body).to eq('columns' => [], 'stage_messages' => {})
    end

    it 'returns the saved settings to agents' do
      account.update!(settings: { 'kanban' => { 'columns' => %w[lead proposta] } })

      get url, headers: agent.create_new_auth_token, as: :json

      expect(response.parsed_body['columns']).to eq(%w[lead proposta])
    end
  end

  describe 'PATCH /api/v1/accounts/{account.id}/kanban_settings' do
    it 'does not let agents change the board' do
      patch url, params: { columns: ['lead'] }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(account.reload.settings['kanban']).to be_nil
    end

    it 'saves normalized columns and stage messages for administrators' do
      patch url,
            params: {
              columns: [' lead ', 'proposta', 'lead', ''],
              stage_messages: { 'proposta' => { 'text' => 'Oi {{nome}}', 'is_private' => false } }
            },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:success)
      kanban = account.reload.settings['kanban']
      expect(kanban['columns']).to eq(%w[lead proposta])
      expect(kanban['stage_messages']).to eq('proposta' => { 'text' => 'Oi {{nome}}', 'is_private' => false })
    end

    it 'keeps the keys that are not sent and the other account settings' do
      account.update!(settings: { 'auto_resolve_after' => 60, 'kanban' => { 'columns' => ['lead'] } })

      patch url,
            params: { stage_messages: { 'lead' => { 'text' => 'Novo lead' } } },
            headers: admin.create_new_auth_token,
            as: :json

      settings = account.reload.settings
      expect(settings['auto_resolve_after']).to eq(60)
      expect(settings['kanban']['columns']).to eq(['lead'])
      expect(settings['kanban']['stage_messages']['lead']).to eq('text' => 'Novo lead', 'is_private' => true)
    end
  end
end
