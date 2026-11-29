require 'rails_helper'

RSpec.describe 'Evolution inboxes API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:base) { "/api/v1/accounts/#{account.id}/evolution_inboxes" }

  around do |example|
    with_modified_env(EVOLUTION_API_URL: 'https://evo.test', EVOLUTION_API_KEY: 'secret') { example.run }
  end

  it 'tells administrators whether Evolution is configured' do
    get base, headers: admin.create_new_auth_token, as: :json

    expect(response.parsed_body).to eq('configured' => true)
  end

  it 'is limited to administrators' do
    post base, params: { name: 'Vendas' }, headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  it 'returns the QR code of an Evolution inbox' do
    channel = create(:channel_api, account: account, webhook_url: 'https://evo.test/chatwoot/webhook/vendas-1-abc')
    inbox = create(:inbox, account: account, channel: channel)
    stub_request(:get, 'https://evo.test/instance/connect/vendas-1-abc')
      .to_return(status: 200, body: { base64: 'data:image/png;base64,AAA' }.to_json,
                 headers: { 'Content-Type' => 'application/json' })

    post "#{base}/#{inbox.id}/qr", headers: admin.create_new_auth_token, as: :json

    expect(response.parsed_body['qrcode']).to eq('data:image/png;base64,AAA')
  end

  it 'refuses inboxes that are not backed by Evolution' do
    inbox = create(:inbox, account: account)

    get "#{base}/#{inbox.id}", headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
