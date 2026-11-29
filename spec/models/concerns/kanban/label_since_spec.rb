require 'rails_helper'

RSpec.describe Kanban::LabelSince do
  describe '.updated_map' do
    let(:now) { Time.zone.parse('2026-11-29 12:00:00 UTC') }

    it 'adds new labels and drops removed ones' do
      map = described_class.updated_map({ 'lead' => 'x', 'vip' => 'y' }, %w[lead vip], %w[vip proposta], now)

      expect(map).to eq('vip' => 'y', 'proposta' => '2026-11-29T12:00:00Z')
    end

    it 'tolerates a missing map' do
      expect(described_class.updated_map(nil, [], %w[lead], now)).to eq('lead' => '2026-11-29T12:00:00Z')
    end
  end

  it 'records when a label is added to a conversation' do
    conversation = create(:conversation)
    conversation.update!(label_list: %w[proposta])

    expect(conversation.reload.additional_attributes.dig('kanban_label_since', 'proposta')).to be_present
  end
end
