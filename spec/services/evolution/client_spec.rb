require 'rails_helper'

RSpec.describe Evolution::Client do
  let(:client) { described_class.new(url: 'https://evo.test/', api_key: 'secret') }

  it 'maps webhook URLs back to instance names' do
    url = client.webhook_url('Vendas 2-1-abc')

    expect(url).to eq('https://evo.test/chatwoot/webhook/Vendas%202-1-abc')
    expect(client.instance_from_webhook(url)).to eq('Vendas 2-1-abc')
    expect(client.instance_from_webhook('https://other.test/chatwoot/webhook/x')).to be_nil
  end

  it 'sends the api key and returns the connection state' do
    stub_request(:get, 'https://evo.test/instance/connectionState/abc')
      .with(headers: { 'apikey' => 'secret' })
      .to_return(status: 200, body: { instance: { state: 'open' } }.to_json, headers: { 'Content-Type' => 'application/json' })

    expect(client.connection_state('abc')).to eq('open')
  end

  it 'raises a readable error when Evolution refuses' do
    stub_request(:post, 'https://evo.test/instance/create')
      .to_return(status: 403, body: { response: { message: ['already in use'] } }.to_json,
                 headers: { 'Content-Type' => 'application/json' })

    expect { client.create_instance('abc') }.to raise_error(Evolution::Client::Error, /403: already in use/)
  end
end
