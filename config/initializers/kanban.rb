# agilizetotal fork: Kanban board hooks that live outside the core models.
Rails.application.config.to_prepare do
  Conversation.include(Kanban::LabelSince) unless Conversation.include?(Kanban::LabelSince)
end
