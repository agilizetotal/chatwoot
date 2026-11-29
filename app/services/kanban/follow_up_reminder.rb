# Posts an activity message on a conversation whose `follow_up` custom
# attribute is due, once per follow-up date (agilizetotal fork). The date that
# was notified is kept in additional_attributes['kanban_follow_up_notified'],
# so rescheduling the follow-up arms the reminder again.
class Kanban::FollowUpReminder
  NOTIFIED_KEY = 'kanban_follow_up_notified'.freeze
  MESSAGES = {
    'pt' => '⏰ Follow-up vencido (agendado para %<time>s).',
    'es' => '⏰ Seguimiento vencido (programado para %<time>s).',
    'en' => '⏰ Follow-up due (scheduled for %<time>s).'
  }.freeze
  # Used when the account has no reporting time zone set.
  DEFAULT_ZONES = { 'pt' => 'America/Sao_Paulo' }.freeze

  attr_reader :conversation

  def initialize(conversation, now: Time.current)
    @conversation = conversation
    @now = now
  end

  def self.due_scope
    Conversation.where.not(status: :resolved)
                .where("conversations.custom_attributes ->> 'follow_up' IS NOT NULL")
                .where("COALESCE(conversations.additional_attributes ->> '#{NOTIFIED_KEY}', '') <> " \
                       "(conversations.custom_attributes ->> 'follow_up')")
  end

  # Returns true when a reminder was posted.
  def perform
    raw = conversation.custom_attributes&.dig('follow_up').to_s
    due = parse(raw)
    return false if due && due > @now

    post_reminder(due) if due
    mark_notified(raw)
    due.present?
  end

  private

  def parse(raw)
    Time.zone.parse(raw)
  rescue ArgumentError
    nil
  end

  def post_reminder(due)
    conversation.messages.create!(
      account_id: conversation.account_id,
      inbox_id: conversation.inbox_id,
      message_type: :activity,
      content: format(template, time: formatted(due))
    )
  end

  def language
    conversation.account.locale.to_s.split('_').first
  end

  def template
    MESSAGES[language] || MESSAGES['en']
  end

  def formatted(due)
    zone = conversation.account.reporting_timezone.presence || DEFAULT_ZONES[language]
    return due.utc.strftime('%d/%m/%Y %H:%M UTC') if zone.blank?

    due.in_time_zone(zone).strftime('%d/%m/%Y %H:%M')
  rescue ArgumentError
    due.utc.strftime('%d/%m/%Y %H:%M UTC')
  end

  # update_column on purpose: the marker is bookkeeping and must not fire
  # conversation events or touch updated_at.
  def mark_notified(raw)
    attributes = (conversation.additional_attributes || {}).merge(NOTIFIED_KEY => raw)
    conversation.update_column(:additional_attributes, attributes) # rubocop:disable Rails/SkipsModelValidations
  end
end
