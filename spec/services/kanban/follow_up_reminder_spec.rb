require 'rails_helper'

RSpec.describe Kanban::FollowUpReminder do
  let(:account) { create(:account, locale: 'pt_BR') }
  let(:conversation) { create(:conversation, account: account) }

  def schedule(time)
    conversation.update!(custom_attributes: { 'follow_up' => time.utc.iso8601 })
  end

  it 'posts one activity message when the follow-up is due' do
    schedule(2.hours.ago)

    expect { described_class.new(conversation.reload).perform }
      .to change { conversation.messages.activity.count }.by(1)
    expect(conversation.messages.activity.last.content).to start_with('⏰ Follow-up vencido')
    expect(described_class.due_scope).not_to include(conversation)
  end

  it 'does nothing before the follow-up time' do
    schedule(2.hours.from_now)

    expect(described_class.new(conversation.reload).perform).to be(false)
    expect(conversation.reload.additional_attributes).not_to have_key(described_class::NOTIFIED_KEY)
  end

  it 'arms again when the follow-up is rescheduled' do
    schedule(2.hours.ago)
    described_class.new(conversation.reload).perform
    schedule(1.hour.ago)

    expect(described_class.due_scope).to include(conversation)
  end

  it 'leaves resolved conversations alone' do
    schedule(2.hours.ago)
    conversation.update!(status: :resolved)

    expect(described_class.due_scope).not_to include(conversation)
  end
end
