require "mongo"
require "logger"

module WebDataCollector
  class MongoDatabaseConnector
    def initialize(config, logger = nil)
      @logger = logger
      settings = config[:database]
      @fields = config[:source]["fields"]
      DatabaseSettings.validate!(settings, @fields)
      @unique_field = settings["unique_field"]
      timeout = settings.fetch("timeout", 5).to_f

      @client = Mongo::Client.new(
        DatabaseSettings.mongodb_uri(settings),
        database: settings["name"],
        server_selection_timeout: timeout,
        connect_timeout: timeout,
        timeout_ms: (timeout * 1000).ceil,
        logger: logger || Logger.new(File::NULL)
      )
      @collection = @client[settings["collection"]]
      @collection.indexes.create_one({ @unique_field => 1 }, unique: true)
    rescue StandardError => e
      @client&.close
      @logger&.error("MongoDB initialization error: #{e.message}")
      raise
    end

    def save(collection)
      documents = collection.map do |item|
        document = @fields.keys.to_h { |field| [field, item[field]] }
        value = document[@unique_field]
        unless (value.is_a?(String) && !value.strip.empty?) ||
               value.is_a?(Integer) || (value.is_a?(Float) && value.finite?)
          raise ArgumentError, "Unique field must contain a non-empty string or a number"
        end
        document
      end

      saved = documents.sum do |document|
        result = @collection.update_one(
          { @unique_field => document[@unique_field] },
          { "$setOnInsert" => document },
          upsert: true
        )
        result.upserted_count
      end

      @logger&.info("Inserted records: #{saved}")
      saved
    rescue StandardError => e
      @logger&.error("MongoDB save error: #{e.message}")
      raise
    end

    def all
      collection = ItemCollection.new
      @collection.find.sort("_id" => 1).each do |document|
        attributes = @fields.keys.to_h { |field| [field, document[field]] }
        collection.add(Item.new(@fields.keys, attributes))
      end
      collection
    rescue StandardError => e
      @logger&.error("MongoDB read error: #{e.message}")
      raise
    end

    def count
      @collection.count_documents({})
    rescue StandardError => e
      @logger&.error("MongoDB count error: #{e.message}")
      raise
    end

    def close
      @client.close
    end
  end
end
