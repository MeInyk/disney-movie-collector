require "sqlite3"
require "fileutils"

module WebDataCollector
  class DatabaseConnector
    def initialize(config, logger = nil)
      @logger = logger
      @settings = config[:database]
      @fields = config[:source]["fields"]
      @table = @settings["table"]
      @unique_field = @settings["unique_field"]

      DatabaseSettings.validate!(@settings, @fields)

      validate_identifier!(@table)
      @fields.keys.each { |field| validate_identifier!(field) }

      FileUtils.mkdir_p(File.dirname(@settings["path"]))

      @db = SQLite3::Database.new(@settings["path"])
      @db.results_as_hash = true

      create_table
    rescue StandardError => e
      @db&.close
      @logger&.error("Database initialization error: #{e.message}")
      raise
    end

    def create_table
      columns = @fields.map do |name, options|
        type = case options["type"]
               when "integer" then "INTEGER"
               when "float" then "REAL"
               else "TEXT"
               end

        constraint = name == @unique_field ? " NOT NULL UNIQUE" : ""

        "#{quoted_identifier(name)} #{type}#{constraint}"
      end

      @db.execute(
        "CREATE TABLE IF NOT EXISTS #{quoted_identifier(@table)} (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          #{columns.join(', ')}
        )"
      )
    end

    def save(collection)
      fields = @fields.keys
      placeholders = Array.new(fields.size, "?").join(", ")

      sql = "INSERT INTO #{quoted_identifier(@table)} (#{fields.map { |field| quoted_identifier(field) }.join(', ')})
             VALUES (#{placeholders})
             ON CONFLICT(#{quoted_identifier(@unique_field)}) DO NOTHING"

      saved = 0

      @db.transaction do
        collection.each do |item|
          values = fields.map { |field| item[field] }

          @db.execute(sql, values)
          saved += @db.changes
        end
      end

      @logger&.info("Inserted records: #{saved}")

      saved
    rescue StandardError => e
      @logger&.error("Database save error: #{e.message}")
      raise
    end

    def all
      collection = ItemCollection.new

      @db.execute("SELECT * FROM #{quoted_identifier(@table)} ORDER BY id").each do |row|
        attributes = @fields.keys.to_h do |field|
          [field, row[field]]
        end

        collection.add(Item.new(@fields.keys, attributes))
      end

      collection
    rescue StandardError => e
      @logger&.error("Database read error: #{e.message}")
      raise
    end

    def count
      @db.get_first_value("SELECT COUNT(*) FROM #{quoted_identifier(@table)}")
    rescue StandardError => e
      @logger&.error("Database count error: #{e.message}")
      raise
    end

    def close
      @db.close
    end

    private

    def quoted_identifier(name)
      validate_identifier!(name)
      %Q("#{name}")
    end

    def validate_identifier!(name)
      unless name.to_s.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/)
        raise ArgumentError, "Invalid SQL identifier: #{name}"
      end
    end
  end
end
