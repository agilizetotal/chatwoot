# Creates a WhatsApp inbox backed by an Evolution API instance (agilizetotal
# fork): a new instance on the Evolution server, its native Chatwoot
# integration pointed at this account, and the API inbox Evolution creates.
# The agent then scans the QR code (Api::V1::Accounts::EvolutionInboxesController#qr).
class Evolution::InboxBuilder
  pattr_initialize [:account!, :user!, :name!]

  def perform
    instance = instance_name
    client.create_instance(instance)
    client.set_chatwoot(instance, chatwoot_settings)
    inbox = find_inbox(instance)
    raise Evolution::Client::Error, 'Evolution did not create the inbox' unless inbox

    inbox
  end

  private

  def client
    @client ||= Evolution::Client.new
  end

  # Readable and unique on the Evolution server, which is shared by accounts.
  def instance_name
    slug = name.to_s.parameterize.first(30).presence || 'whatsapp'
    "#{slug}-#{account.id}-#{SecureRandom.hex(3)}"
  end

  def chatwoot_settings
    {
      enabled: true,
      accountId: account.id.to_s,
      token: user.access_token.token,
      url: chatwoot_url,
      signMsg: true,
      signDelimiter: "\n",
      reopenConversation: true,
      conversationPending: false,
      nameInbox: name,
      mergeBrazilContacts: true,
      importContacts: false,
      importMessages: false,
      daysLimitImportMessages: 0,
      autoCreate: true
    }
  end

  def chatwoot_url
    ENV.fetch('EVOLUTION_CHATWOOT_URL', nil).presence || ENV.fetch('FRONTEND_URL', '')
  end

  def find_inbox(instance)
    webhook = client.webhook_url(instance)
    account.inboxes.where(channel_type: 'Channel::Api')
           .joins('INNER JOIN channel_api ON channel_api.id = inboxes.channel_id')
           .find_by(channel_api: { webhook_url: webhook })
  end
end
