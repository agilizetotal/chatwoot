# Remembers when each label was added to a conversation (agilizetotal fork),
# in additional_attributes['kanban_label_since'] = { 'proposta' => ISO time }.
# The Kanban board reads it to show how long a card has been in its stage, no
# matter where the label was changed (board, sidebar, automation, API).
module Kanban::LabelSince
  extend ActiveSupport::Concern

  KEY = 'kanban_label_since'.freeze

  included do
    after_update_commit :kanban_track_label_since
  end

  def self.updated_map(map, previous_labels, current_labels, now = Time.current)
    map = (map.is_a?(Hash) ? map : {}).slice(*current_labels)
    (current_labels - previous_labels).each { |label| map[label] = now.utc.iso8601 }
    map
  end

  private

  def kanban_track_label_since
    previous_labels, current_labels = previous_changes[:label_list]
    return unless previous_labels.is_a?(Array) && current_labels.is_a?(Array)

    attributes = additional_attributes.is_a?(Hash) ? additional_attributes.dup : {}
    attributes[KEY] = Kanban::LabelSince.updated_map(attributes[KEY], previous_labels, current_labels)
    # update_column: bookkeeping only, no second round of conversation events.
    update_column(:additional_attributes, attributes) # rubocop:disable Rails/SkipsModelValidations
  end
end
