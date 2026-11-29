# WhatsApp inboxes through the Evolution API (agilizetotal fork): create the
# inbox from a name, then show the QR code (or pairing code) until it connects.
class Api::V1::Accounts::EvolutionInboxesController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :ensure_configured, except: [:index]
  before_action :fetch_instance, only: [:show, :qr]

  rescue_from Evolution::Client::Error do |error|
    render json: { error: error.message }, status: :bad_gateway
  end

  def index
    render json: { configured: Evolution::Client.configured? }
  end

  def create
    name = params.require(:name).to_s.strip.first(100)
    return render json: { error: 'name is required' }, status: :unprocessable_entity if name.blank?

    inbox = Evolution::InboxBuilder.new(account: Current.account, user: Current.user, name: name).perform
    render json: { inbox_id: inbox.id, name: inbox.name }
  end

  def show
    render json: { state: client.connection_state(@instance) }
  end

  def qr
    number = params[:number].to_s.gsub(/\D/, '').presence
    data = client.connect(@instance, number: number)
    render json: {
      state: data.dig('instance', 'state'),
      qrcode: data['base64'],
      pairing_code: data['pairingCode']
    }
  end

  private

  def client
    @client ||= Evolution::Client.new
  end

  def ensure_configured
    render json: { error: 'Evolution API is not configured' }, status: :unprocessable_entity unless Evolution::Client.configured?
  end

  def fetch_instance
    inbox = Current.account.inboxes.find(params[:id])
    @instance = inbox.channel_type == 'Channel::Api' ? client.instance_from_webhook(inbox.channel.webhook_url) : nil
    render json: { error: 'not an Evolution inbox' }, status: :not_found unless @instance
  end
end
