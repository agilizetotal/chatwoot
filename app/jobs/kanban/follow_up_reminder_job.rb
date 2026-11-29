# Runs every few minutes (config/schedule.yml) and posts the reminder of every
# follow-up that became due since the last run (agilizetotal fork).
class Kanban::FollowUpReminderJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Kanban::FollowUpReminder.due_scope.find_each do |conversation|
      Kanban::FollowUpReminder.new(conversation).perform
    rescue StandardError => e
      Rails.logger.error("[kanban] follow-up reminder failed for conversation #{conversation.id}: #{e.message}")
    end
  end
end
