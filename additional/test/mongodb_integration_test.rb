require "./test/test_helper"
require "minitest/mock"
require "mongo"
require "mechanize"
require "securerandom"
require "logger"
require "stringio"
require "fileutils"
require "yaml"
require "json"
require "csv"

class MongoDBIntegrationTest < Minitest::Test
  def setup
    skip "Run bundle exec rake test_mongodb to include MongoDB integration" unless ENV["MONGODB_TEST_URI"]

    @directory = Dir.mktmpdir
    @database_name = "web_data_collector_test_#{SecureRandom.hex(8)}"
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["database"] = {
      "adapter" => "mongodb", "uri" => ENV.fetch("MONGODB_TEST_URI"),
      "name" => @database_name, "collection" => "movies",
      "unique_field" => "url", "timeout" => 3
    }
    @settings["output"]["directory"] = File.join(@directory, "output")
    @settings["logging"]["path"] = File.join(@directory, "application.log")
    @settings["images"]["enabled"] = false
    @settings["archive"]["path"] = File.join(@directory, "movies.zip")
    @config_path = File.join(@directory, "settings.yml")
    File.write(@config_path, YAML.dump(@settings))
    @config = @settings.transform_keys(&:to_sym)
    @client = Mongo::Client.new(
      ENV.fetch("MONGODB_TEST_URI"), database: @database_name,
      server_selection_timeout: 3, timeout_ms: 3000, logger: Logger.new(File::NULL)
    )
    @database = WebDataCollector::DatabaseFactory.build(@config)
    @collection = WebDataCollector::ItemCollection.new
    @collection.add(
      WebDataCollector::Item.new(
        @settings["source"]["fields"].keys,
        title: "Мавка: Лісова пісня", release_date: "2023", url: "https://example.com/mavka"
      )
    )
    @collection.add(
      WebDataCollector::Item.new(
        @settings["source"]["fields"].keys,
        title: "Frozen", release_date: "2013", url: "https://example.com/frozen"
      )
    )
  end

  def teardown
    @database&.close
    if @client && @database_name&.match?(/\Aweb_data_collector_test_[0-9a-f]{16}\z/)
      @client.database.drop
    end
  ensure
    @client&.close
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_round_trip_reconnect_and_duplicate_prevention
    assert_instance_of WebDataCollector::MongoDatabaseConnector, @database
    assert_equal 2, @database.save(@collection)
    assert_equal 2, @database.count
    assert_equal @collection.to_a, @database.all.to_a
    assert_equal 0, @database.save(@collection)

    @collection.first.title = "Changed title"
    assert_equal 0, @database.save(@collection)
    @database.close
    @database = WebDataCollector::DatabaseFactory.build(@config)

    assert_equal 2, @database.count
    assert_equal "Мавка: Лісова пісня", @database.all.first.title
  end

  def test_unique_index_protects_against_direct_duplicate_inserts
    @database.save(@collection)

    error = assert_raises(Mongo::Error::OperationFailure) do
      @client["movies"].insert_one("title" => "Duplicate", "url" => @collection.first.url)
    end

    assert_equal 11000, error.code
    assert_equal 2, @database.count
  end

  def test_empty_collection
    assert @database.all.empty?
    assert_equal 0, @database.save(WebDataCollector::ItemCollection.new)
    assert_equal 0, @database.count
  end

  def test_invalid_unique_value_is_rejected_before_writing
    @collection.find { |item| item.title == "Frozen" }.url = { "$ne" => nil }

    assert_raises(ArgumentError) { @database.save(@collection) }
    assert_equal 0, @database.count
  end

  def test_numeric_and_empty_values_are_preserved
    @database.close
    @settings["source"]["fields"].merge!(
      "year" => { "selector" => "td", "type" => "integer" },
      "rating" => { "selector" => "td", "type" => "float" }
    )
    @database = WebDataCollector::DatabaseFactory.build(@config)
    collection = WebDataCollector::ItemCollection.new
    collection.add(
      WebDataCollector::Item.new(
        @settings["source"]["fields"].keys,
        title: "true", year: 2023, rating: 7.5, url: "https://example.com/typed"
      )
    )

    assert_equal 1, @database.save(collection)
    item = @database.all.first
    assert_equal "true", item.title
    assert_equal 2023, item.year
    assert_equal 7.5, item.rating
    assert_nil item.directors
  end

  def test_engine_uses_mongodb_with_real_parser_and_exports
    with_fixture_page do
      capture_io { WebDataCollector::Engine.new(@config_path).run }
      capture_io { WebDataCollector::Engine.new(@config_path).run }
    end

    assert_equal 2, @database.count
    assert_equal ["Frozen", "Frozen II"], @database.all.map(&:title)
    output = @settings["output"]["directory"]
    json = JSON.parse(File.read(File.join(output, "movies.json")))
    yaml = YAML.safe_load_file(File.join(output, "movies.yaml"))
    csv = CSV.read(File.join(output, "movies.csv"), headers: true)

    assert_equal ["Frozen", "Frozen II"], json.map { |item| item.fetch("title") }
    assert_equal json, yaml
    assert_equal 2, csv.size
  end

  def test_dsl_filters_and_saves_to_mongodb
    pipeline = WebDataCollector::Dsl::Pipeline.new("MongoDB integration")
    source = @settings["source"]
    pipeline.source(source["url"])
    pipeline.extract(source["table_selector"], index: source["table_index"], rows: source["row_selector"])
    source["fields"].each do |name, options|
      pipeline.field(
        name, selector: options["selector"], attribute: options["attribute"], type: options["type"]
      )
    end
    pipeline.filter { |movie| movie.title == "Frozen" }
    pipeline.save_to(
      :mongodb, uri: ENV.fetch("MONGODB_TEST_URI"), name: @database_name,
      collection: "movies", unique_field: :url, timeout: 3
    )
    path = File.join(@directory, "filtered.yaml")
    pipeline.export(:yaml, path: path)
    pipeline.settings["logging"]["path"] = File.join(@directory, "dsl.log")

    with_fixture_page do
      capture_io { WebDataCollector::Dsl::Runner.new(pipeline).run }
    end

    assert_equal 1, @database.count
    assert_equal ["Frozen"], @database.all.map(&:title)
    assert_equal ["Frozen"], YAML.safe_load_file(path).map { |item| item.fetch("title") }
  end

  def test_async_engine_saves_to_mongodb
    with_fixture_page do
      capture_io do
        task = WebDataCollector::Engine.new(@config_path).run_async
        assert_equal ["Frozen", "Frozen II"], task.value(timeout: 5).map(&:title)
        assert_equal :completed, task.status
      end
    end

    assert_equal 2, @database.count
    assert_equal ["Frozen", "Frozen II"], @database.all.map(&:title)
    assert File.file?(@settings["archive"]["path"])
  end

  def test_connection_failure_is_logged
    output = StringIO.new
    config = @config.merge(
      database: @settings["database"].merge("uri" => "mongodb://127.0.0.1:1", "timeout" => 0.1)
    )

    assert_raises(Mongo::Error) do
      WebDataCollector::DatabaseFactory.build(config, Logger.new(output))
    end
    assert_includes output.string, "MongoDB initialization error"
  end

  private

  def with_fixture_page
    agent = Mechanize.new
    page = Mechanize::Page.new(
      URI(@settings["source"]["url"]), { "content-type" => "text/html" },
      File.read("test/fixtures/movies.html"), 200, agent
    )
    agent.stub(:get, page) do
      Mechanize.stub(:new, agent) { yield }
    end
  end
end
