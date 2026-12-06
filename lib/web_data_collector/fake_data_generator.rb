require "faker"

module WebDataCollector
  class FakeDataGenerator
    def initialize(fields)
      raise ArgumentError, "Fields must be a collection of names" unless fields.respond_to?(:map)
      @fields = fields.map { |field| SettingChecks.field_name!(field).dup.freeze }.freeze
      raise ArgumentError, "Duplicate generator field" unless @fields.uniq.size == @fields.size
      @next_id = 0
    end

    def generate(count = 10)
      unless count.is_a?(Integer) && count >= 0
        raise ArgumentError, "Record count must be a non-negative integer"
      end
      collection = ItemCollection.new
      count.times do
        @next_id += 1
        attributes = @fields.to_h { |field| [field, generate_value(field)] }
        collection.add(Item.new(@fields, attributes))
      end
      collection
    end

    private

    def generate_value(field)
      case field
      when "title", "based_on"
        Faker::Book.title
      when "release_date"
        Faker::Date.between(from: "1937-01-01", to: "2025-12-31").strftime("%B %d, %Y")
      when "directors", "writers", "producers", "composers"
        Faker::Name.name
      when "url"
        "https://example.com/movies/#{@next_id}"
      end
    end
  end
end
