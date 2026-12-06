module WebDataCollector
  class DatabaseFactory
    def self.build(config, logger = nil)
      case config[:database]["adapter"]
      when "sqlite"
        DatabaseConnector.new(config, logger)
      when "mongodb"
        MongoDatabaseConnector.new(config, logger)
      else
        raise ArgumentError, "Unsupported database adapter"
      end
    end
  end
end
