require "./test/test_helper"

class DatabaseConnectorTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir

    @config = WebDataCollector::Configurator.new(
      "config/settings.yml"
    )

    @config[:database]["path"] = File.join(
      @directory, "test.sqlite3"
    )

    @database = WebDataCollector::DatabaseConnector.new(
      @config
    )

    @fields = @config[:source]["fields"].keys
    @collection = WebDataCollector::ItemCollection.new

    @collection.add(
      WebDataCollector::Item.new(
        @fields,
        {
          title: "Frozen",
          release_date: "November 27, 2013",
          url: "https://example.com/frozen"
        }
      )
    )

    @collection.add(
      WebDataCollector::Item.new(
        @fields,
        {
          title: "Moana",
          release_date: "November 23, 2016",
          url: "https://example.com/moana"
        }
      )
    )
  end

  def teardown
    @database&.close
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_database_creation
    assert File.exist?(@config[:database]["path"])
  end

  def test_empty_database
    assert_equal 0, @database.count
  end

  def test_save_records
    assert_equal 2, @database.save(@collection)
    assert_equal 2, @database.count
  end

  def test_read_records
    @database.save(@collection)

    result = @database.all

    assert_equal 2, result.size
    assert_equal ["Frozen", "Moana"], result.map(&:title)
  end

  def test_duplicate_prevention
    @database.save(@collection)

    assert_equal 0, @database.save(@collection)
    assert_equal 2, @database.count
  end

  def test_empty_collection
    collection = WebDataCollector::ItemCollection.new

    assert_equal 0, @database.save(collection)
    assert_equal 0, @database.count
  end
end