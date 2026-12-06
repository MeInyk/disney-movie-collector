require "./test/test_helper"
require "yaml"
require "json"
require "csv"
require "sqlite3"
require "fileutils"

class EngineTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir

    settings = YAML.safe_load_file("config/settings.yml")

    @database_path = File.join(@directory, "movies.sqlite3")
    @output_path = File.join(@directory, "output")
    @log_path = File.join(@directory, "application.log")
    @config_path = File.join(@directory, "settings.yml")

    settings["database"]["path"] = @database_path
    settings["output"]["directory"] = @output_path
    settings["logging"]["path"] = @log_path
    settings["images"]["enabled"] = false
    settings["archive"]["path"] = File.join(@output_path, "movies.zip")

    File.write(@config_path, YAML.dump(settings))

    fields = settings["source"]["fields"].keys

    generator = WebDataCollector::FakeDataGenerator.new(fields)
    @collection = generator.generate(5)
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  def run_engine
    capture_io do
      WebDataCollector::Engine.new(@config_path).run(
        collection: @collection
      )
    end
  end

  def test_database_creation
    run_engine

    assert File.exist?(@database_path)
  end

  def test_database_records
    run_engine

    database = SQLite3::Database.new(@database_path)

    begin
      count = database.get_first_value(
        "SELECT COUNT(*) FROM movies"
      )

      assert_equal 5, count
    ensure
      database.close
    end
  end

  def test_json_export
    run_engine

    path = File.join(@output_path, "movies.json")
    data = JSON.parse(File.read(path))

    assert_equal 5, data.size
  end

  def test_csv_export
    run_engine

    path = File.join(@output_path, "movies.csv")
    data = CSV.read(path, headers: true)

    assert_equal 5, data.size
  end

  def test_yaml_only_export
    settings = YAML.safe_load_file(@config_path)
    settings["output"]["formats"] = ["yaml"]
    File.write(@config_path, YAML.dump(settings))

    run_engine

    data = YAML.safe_load_file(File.join(@output_path, "movies.yaml"))

    assert_equal @collection.map(&:title), data.map { |record| record.fetch("title") }
    refute File.exist?(File.join(@output_path, "movies.json"))
    refute File.exist?(File.join(@output_path, "movies.csv"))
  end

  def test_logging
    run_engine

    content = File.read(@log_path)

    assert_includes content, "Application started"
    assert_includes content, "Application completed successfully"
  end

  def test_duplicate_prevention
    run_engine
    run_engine

    database = SQLite3::Database.new(@database_path)

    begin
      count = database.get_first_value(
        "SELECT COUNT(*) FROM movies"
      )

      assert_equal 5, count
    ensure
      database.close
    end
  end

  def test_empty_supplied_collection_completes_with_empty_exports
    @collection = WebDataCollector::ItemCollection.new
    stdout, = run_engine
    assert_includes stdout, "Saved records: 0"
    assert_equal [], JSON.parse(File.read(File.join(@output_path, "movies.json")))
    assert_equal [], YAML.safe_load_file(File.join(@output_path, "movies.yaml"))
    assert_equal 0, CSV.read(File.join(@output_path, "movies.csv"), headers: true).size
    assert File.file?(File.join(@output_path, "movies.zip"))
  end
end
