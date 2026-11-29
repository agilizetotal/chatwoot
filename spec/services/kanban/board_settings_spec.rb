require 'rails_helper'

RSpec.describe Kanban::BoardSettings do
  describe '.normalize' do
    it 'cleans, dedupes and caps the columns' do
      titles = [' a ', 'b', 'a', nil, ''] + (1..30).map { |i| "c#{i}" }
      columns = described_class.normalize('columns' => titles)['columns']

      expect(columns.first(2)).to eq(%w[a b])
      expect(columns.size).to eq(described_class::MAX_COLUMNS)
    end

    it 'defaults stage messages to private notes and truncates long text' do
      messages = described_class.normalize(
        'stage_messages' => { 'x' => { 'text' => 'y' * 3000 }, 'z' => 'not a hash' }
      )['stage_messages']

      expect(messages['x']['is_private']).to be(true)
      expect(messages['x']['text'].length).to eq(described_class::MAX_MESSAGE_LENGTH)
      expect(messages['z']).to eq('text' => '', 'is_private' => true)
    end

    it 'keeps only whole-day stage limits between 1 and 365' do
      limits = described_class.normalize(
        'stage_limits' => { 'proposta' => '3', 'lead' => 0, 'x' => 'abc', 'y' => 999, ' ' => 2 }
      )['stage_limits']

      expect(limits).to eq('proposta' => 3)
    end

    it 'treats anything that is not a hash as empty' do
      expect(described_class.normalize('stage_messages' => 'oops')['stage_messages']).to eq({})
      expect(described_class.normalize(nil)).to eq('columns' => [], 'stage_messages' => {})
    end
  end
end
