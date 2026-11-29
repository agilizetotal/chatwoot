# Minimal client for the Evolution API v2 (agilizetotal fork), used to create
# WhatsApp inboxes from inside Chatwoot. The server is configured once for the
# whole installation:
#
#   EVOLUTION_API_URL       https://api.example.com
#   EVOLUTION_API_KEY       global API key of the Evolution server
#   EVOLUTION_CHATWOOT_URL  how Evolution reaches this Chatwoot (default FRONTEND_URL)
class Evolution::Client
  class Error < StandardError; end

  TIMEOUT = 20

  def self.configured?
    ENV['EVOLUTION_API_URL'].present? && ENV['EVOLUTION_API_KEY'].present?
  end

  def initialize(url: ENV.fetch('EVOLUTION_API_URL', ''), api_key: ENV.fetch('EVOLUTION_API_KEY', ''))
    @base = url.to_s.chomp('/')
    @api_key = api_key.to_s
  end

  def create_instance(name)
    request(:post, '/instance/create', instanceName: name, integration: 'WHATSAPP-BAILEYS', qrcode: false)
  end

  def set_chatwoot(name, settings)
    request(:post, "/chatwoot/set/#{encode(name)}", settings)
  end

  # Starts the connection and returns { 'base64' => QR image, 'pairingCode' => ... }.
  # With a phone number Evolution also returns an 8 character pairing code.
  def connect(name, number: nil)
    path = "/instance/connect/#{encode(name)}"
    path += "?number=#{encode(number)}" if number.present?
    request(:get, path)
  end

  # 'open', 'connecting' or 'close'.
  def connection_state(name)
    request(:get, "/instance/connectionState/#{encode(name)}").dig('instance', 'state')
  end

  # The URL Evolution registers as the inbox webhook; it identifies the instance.
  def webhook_url(name)
    "#{@base}/chatwoot/webhook/#{encode(name)}"
  end

  def instance_from_webhook(url)
    prefix = "#{@base}/chatwoot/webhook/"
    return unless url.to_s.start_with?(prefix)

    CGI.unescape(url.to_s.delete_prefix(prefix)).presence
  end

  private

  def encode(value)
    ERB::Util.url_encode(value.to_s)
  end

  def request(method, path, body = nil)
    response = HTTParty.send(
      method, "#{@base}#{path}",
      headers: { 'apikey' => @api_key, 'Content-Type' => 'application/json' },
      body: body&.to_json,
      timeout: TIMEOUT
    )
    raise Error, error_message(response) unless response.success?

    response.parsed_response.is_a?(Hash) ? response.parsed_response : {}
  rescue HTTParty::Error, Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED => e
    raise Error, e.message
  end

  def error_message(response)
    parsed = response.parsed_response
    detail = parsed.is_a?(Hash) ? (parsed.dig('response', 'message') || parsed['message'] || parsed['error']) : nil
    "Evolution #{response.code}: #{Array(detail).flatten.join(', ').presence || response.body.to_s.first(200)}"
  end
end
