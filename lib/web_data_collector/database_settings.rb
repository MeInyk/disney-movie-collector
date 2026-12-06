module WebDataCollector
  class DatabaseSettings
    def self.validate!(settings, fields)
      SettingChecks.mapping!(settings, "database", keys: %w[adapter path table unique_field uri uri_env name collection timeout])

      unless fields.key?(settings["unique_field"])
        raise ArgumentError, "Invalid unique field"
      end

      fields.each_key { |name| validate_identifier!(name, "field name") }

      case settings["adapter"]
      when "sqlite"
        SettingChecks.path!(settings["path"], "Database path")
        validate_identifier!(settings["table"], "table name")
        names = fields.keys.map(&:downcase)
        if names.include?("id") || names.uniq.size != names.size
          raise ArgumentError, "SQLite field names must be distinct ignoring case and cannot use reserved id"
        end
        if settings["table"].downcase.start_with?("sqlite_")
          raise ArgumentError, "The sqlite_ table prefix is reserved"
        end
      when "mongodb"
        validate_identifier!(settings["name"], "MongoDB database name")
        if settings["name"].bytesize >= 64
          raise ArgumentError, "MongoDB database name must be shorter than 64 bytes"
        end
        validate_identifier!(settings["collection"], "MongoDB collection name")
        raise ArgumentError, "The _id field is reserved by MongoDB" if fields.key?("_id")

        timeout = settings.fetch("timeout", 5)
        unless (timeout.is_a?(Integer) || timeout.is_a?(Float)) &&
               timeout.finite? && timeout.positive?
          raise ArgumentError, "MongoDB timeout must be a positive number"
        end

        validate_mongodb_uri!(settings)
      else
        raise ArgumentError, "Unsupported database adapter"
      end

      true
    end

    def self.mongodb_uri(settings)
      if settings.key?("uri_env")
        variable = settings["uri_env"]
        validate_identifier!(variable, "MongoDB environment variable")
        uri = ENV.fetch(variable) do
          raise ArgumentError, "MongoDB environment variable is not set: #{variable}"
        end
      else
        uri = settings["uri"]
      end

      require_string!(uri, "MongoDB URI")
      uri
    end

    def self.validate_mongodb_uri!(settings)
      require "mongo"

      uri = mongodb_uri(settings)
      begin
        Mongo::URI.get(uri)
      rescue Mongo::Error, ArgumentError
        raise ArgumentError, "Invalid MongoDB URI"
      end
    end

    def self.require_string!(value, label)
      unless value.is_a?(String) && !value.strip.empty?
        raise ArgumentError, "#{label} is required and must be a non-empty string"
      end
    end

    def self.validate_identifier!(name, label)
      unless name.is_a?(String) && name.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/)
        raise ArgumentError, "Invalid #{label}"
      end
    end
  end
end
