require "./test/test_helper"
require "sqlite3"
require "logger"
require "stringio"
require "fileutils"

class SQLiteFailureTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @path = File.join(@directory, "movies.sqlite3")
    @fields = { "title" => { "type" => "string" }, "year" => { "type" => "integer" },
                "rating" => { "type" => "float" }, "url" => { "type" => "url" } }
    @config = { source: { "fields" => @fields }, database: {
      "adapter" => "sqlite", "path" => @path, "table" => "movies", "unique_field" => "url"
    } }
    @log = StringIO.new
    @database = WebDataCollector::DatabaseConnector.new(@config, Logger.new(@log))
  end

  def teardown
    @database&.close
    FileUtils.remove_entry(@directory)
  end

  def test_constraint_failure_rolls_back_the_whole_batch_and_the_connection_can_be_reused
    invalid = collection(item("Valid", "/valid"), item("Missing URL", nil))
    assert_raises(SQLite3::ConstraintException) { @database.save(invalid) }
    assert_equal 0, @database.count
    assert_includes @log.string, "Database save error"
    assert_equal 1, @database.save(collection(item("Recovered", "/recovered")))
    assert_equal ["Recovered"], @database.all.map(&:title)
  end

  def test_parameterized_sql_preserves_quotes_and_sql_like_text
    title = "O'Brien'); DROP TABLE movies; --"
    @database.save(collection(item(title, "/quoted")))
    assert_equal title, @database.all.first.title
    assert_equal 1, @database.count
  end

  def test_duplicate_does_not_replace_saved_values_and_the_unique_constraint_is_in_the_database
    @database.save(collection(item("Original", "/same")))
    assert_equal 0, @database.save(collection(item("Changed", "/same")))
    assert_equal "Original", @database.all.first.title
    external = SQLite3::Database.new(@path)
    assert_raises(SQLite3::ConstraintException) do
      external.execute("INSERT INTO movies (title, url) VALUES (?, ?)", ["Direct duplicate", "/same"])
    end
    assert_equal 1, @database.count
  ensure
    external&.close
  end

  def test_types_unicode_and_empty_values_survive_reopening
    record = WebDataCollector::Item.new(@fields.keys, title: "Мавка, \"Лісова пісня\"", year: 2023, rating: 7.5, url: "/mavka")
    blank = WebDataCollector::Item.new(@fields.keys, title: "", year: nil, rating: 0.0, url: "/blank")
    @database.save(collection(record, blank))
    @database.close
    @database = WebDataCollector::DatabaseConnector.new(@config, Logger.new(@log))
    assert_equal [record.to_h, blank.to_h], @database.all.to_a
    assert_instance_of Integer, @database.all.first.year
    assert_instance_of Float, @database.all.first.rating
  end

  def test_read_and_count_errors_are_logged_and_reraised
    @database.close
    assert_raises(ArgumentError) { @database.all }
    assert_includes @log.string, "Database read error"
    assert_raises(ArgumentError) { @database.count }
    assert_includes @log.string, "Database count error"
  end

  def test_close_is_idempotent
    @database.close
    @database.close
    reopened = WebDataCollector::DatabaseConnector.new(@config)
    assert_equal 0, reopened.count
  ensure
    reopened&.close
  end

  def test_invalid_database_contents_are_reported_and_the_file_can_be_replaced
    bad_path = File.join(@directory, "invalid.sqlite3")
    File.binwrite(bad_path, "This is not a SQLite database")
    config = @config.merge(database: @config[:database].merge("path" => bad_path))
    assert_raises(SQLite3::Exception) { WebDataCollector::DatabaseConnector.new(config, Logger.new(@log)) }
    assert_includes @log.string, "Database initialization error"
    File.rename(bad_path, File.join(@directory, "invalid.backup"))
    assert_equal 0, @database.count
  end

  private

  def item(title, url)
    WebDataCollector::Item.new(@fields.keys, title: title, url: url)
  end

  def collection(*items)
    WebDataCollector::ItemCollection.new.tap { |result| items.each { |record| result.add(record) } }
  end
end
