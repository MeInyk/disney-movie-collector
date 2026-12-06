require "sidekiq"

module WebDataCollector
  class ArchiveMailJob
    include Sidekiq::Job

    sidekiq_options queue: "archive_mail", retry: 3

    def perform(directory)
      store = DeliveryStore.new(directory)
      store.with_lock do
        status = store.status
        return if status["state"] == "sent"

        attempts = status.fetch("attempts", 0) + 1
        begin
          store.write_status("sending", attempts: attempts)
          ArchiveMailer.new.deliver(store)
          store.write_status("sent", attempts: attempts)
          logger.info("Archive mail sent: #{store.metadata.fetch('id')}")
        rescue StandardError => e
          store.write_status("failed", attempts: attempts, error: e.class.name)
          logger.error("Archive mail failed: #{File.basename(directory)} (#{e.class})")
          raise
        end
      end
    end
  end
end
