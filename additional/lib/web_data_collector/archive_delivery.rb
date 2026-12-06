module WebDataCollector
  class ArchiveDelivery
    def initialize(config, logger = nil)
      @settings = config[:delivery] || { "enabled" => false }
      @logger = logger
      DeliverySettings.validate!(@settings, archive: config[:archive])
    end

    def enqueue(archive_path)
      return nil unless @settings["enabled"]

      store = DeliveryStore.create(archive_path, @settings)
      id = BackgroundQueue.push(store)
      raise IOError, "Mail job was not accepted by the queue" unless id

      @logger&.info("Archive mail queued: #{id}; status: #{store.directory}/status.json")
      id
    rescue StandardError => e
      if store
        store.with_lock do
          status = store.status
          if status["state"] == "queued"
            store.write_status("queue_failed", attempts: 0, error: e.class.name)
          end
        end
      end
      @logger&.error("Archive mail queue error: #{e.class}")
      raise
    end
  end
end
