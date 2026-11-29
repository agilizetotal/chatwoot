# Account-wide Kanban board settings (agilizetotal fork), stored in
# account.settings['kanban'] so no migration is needed:
#
#   {
#     'columns' => ['lead', 'proposta'],                       # label titles, in order
#     'stage_messages' => { 'proposta' => { 'text' => '...', 'is_private' => true } },
#     'stage_limits' => { 'proposta' => 7 }                     # alert after N days in the stage
#   }
#
# Every value that comes from a request goes through .normalize, so the stored
# shape is always the one above whatever the client sends.
class Kanban::BoardSettings
  MAX_COLUMNS = 20
  MAX_TITLE_LENGTH = 255
  MAX_MESSAGE_LENGTH = 2000
  MAX_STAGE_DAYS = 365
  KEYS = %w[columns stage_messages stage_limits].freeze

  def initialize(account)
    @account = account
  end

  def to_h
    self.class.normalize(@account.settings&.dig('kanban') || {})
  end

  # Merges the given keys over the stored settings and saves the account.
  def update!(changes)
    current = to_h
    incoming = changes.to_h.stringify_keys
    merged = current.merge(incoming.slice(*KEYS))
    normalized = self.class.normalize(merged)
    @account.settings = (@account.settings || {}).merge('kanban' => normalized)
    @account.save!
    normalized
  end

  def self.normalize(raw)
    raw = (raw.respond_to?(:to_unsafe_h) ? raw.to_unsafe_h : raw.to_h).stringify_keys
    columns = normalize_columns(raw['columns'])
    {
      'columns' => columns,
      'stage_messages' => normalize_stage_messages(raw['stage_messages']),
      'stage_limits' => normalize_stage_limits(raw['stage_limits'])
    }
  end

  def self.normalize_columns(value)
    Array(value).filter_map { |title| title.to_s.strip.presence }
                .map { |title| title.first(MAX_TITLE_LENGTH) }
                .uniq
                .first(MAX_COLUMNS)
  end

  def self.normalize_stage_messages(value)
    hash = value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value
    return {} unless hash.is_a?(Hash)

    hash.each_with_object({}) do |(title, config), result|
      key = title.to_s.strip.first(MAX_TITLE_LENGTH)
      next if key.blank? || result.size >= MAX_COLUMNS * 2

      config = config.respond_to?(:to_unsafe_h) ? config.to_unsafe_h : config
      config = {} unless config.is_a?(Hash)
      config = config.stringify_keys
      text = config['text'].to_s.first(MAX_MESSAGE_LENGTH)
      # Private notes are the safe default: nothing reaches the customer by accident.
      is_private = !ActiveModel::Type::Boolean.new.cast(config['is_private']).eql?(false)
      result[key] = { 'text' => text, 'is_private' => is_private }
    end
  end

  # Whole days between 1 and MAX_STAGE_DAYS; anything else means "no limit".
  def self.normalize_stage_limits(value)
    hash = value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value
    return {} unless hash.is_a?(Hash)

    hash.each_with_object({}) do |(title, days), result|
      key = title.to_s.strip.first(MAX_TITLE_LENGTH)
      number = Integer(days.to_s.strip, exception: false)
      next if key.blank? || number.nil? || !number.between?(1, MAX_STAGE_DAYS) || result.size >= MAX_COLUMNS * 2

      result[key] = number
    end
  end
end
