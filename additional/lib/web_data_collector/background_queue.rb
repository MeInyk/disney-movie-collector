require "sidekiq"
require "uri"

module WebDataCollector
  class BackgroundQueue
    def self.redis_options
      url = ENV.fetch("REDIS_URL", "redis://127.0.0.1:6380/0")
      uri = URI.parse(url)
      unless %w[redis rediss].include?(uri.scheme) && uri.host && !uri.host.empty? &&
             (1..65_535).cover?(uri.port || 6379) && uri.path.match?(/\A(?:\/[0-9]*)?\z/) && !uri.fragment
        raise ArgumentError, "REDIS_URL must be a Redis connection URL"
      end
      { url: url, timeout: 3, pool_timeout: 3 }
    rescue URI::InvalidURIError
      raise ArgumentError, "REDIS_URL must be a Redis connection URL"
    end

    def self.queue_name
      name = ENV.fetch("MAIL_QUEUE", "archive_mail")
      unless name.match?(/\A[a-zA-Z0-9_-]+\z/)
        raise ArgumentError, "MAIL_QUEUE must contain letters, digits, underscores or hyphens"
      end
      name
    end

    def self.push(store)
      pool = Sidekiq::RedisConnection.create(redis_options.merge(size: 1))
      Sidekiq::Client.new(pool: pool).push(
        "class" => ArchiveMailJob, "queue" => queue_name,
        "jid" => store.metadata.fetch("id"), "args" => [store.directory]
      )
    ensure
      pool&.shutdown { |connection| connection.close }
    end

    def self.start_worker(logger: nil)
      WebDataCollector.const_get(:ArchiveMailJob)
      worker = Sidekiq.configure_embed do |config|
        config.redis = redis_options
        config.queues = [queue_name]
        config.concurrency = 2
        config[:timeout] = 15
        config.logger = logger if logger
      end
      worker.run
      worker
    rescue StandardError
      worker&.stop
      raise
    end
  end
end
