require "./test/test_helper"
require "yaml"

class DatabaseSettingsTest < Minitest::Test
  def setup
    @fields = { "title" => {}, "url" => {} }
    @settings = {
      "adapter" => "mongodb",
      "uri" => "mongodb://127.0.0.1:27018",
      "name" => "disney_movies",
      "collection" => "movies",
      "unique_field" => "url",
      "timeout" => 5
    }
  end

  def test_mongodb_configuration_loads_without_a_server
    Dir.mktmpdir do |directory|
      settings = YAML.safe_load_file("config/settings.yml")
      settings["database"] = @settings
      path = File.join(directory, "settings.yml")
      File.write(path, YAML.dump(settings))

      config = WebDataCollector::Configurator.new(path)

      assert_equal @settings, config[:database]
    end
  end

  def test_invalid_mongodb_settings_are_rejected
    invalid_values = [
      ["uri", nil], ["uri", ""], ["uri", "https://localhost"],
      ["uri", "mongodb://localhost:99999"],
      ["name", ""], ["name", "a" * 64], ["collection", "invalid.name"],
      ["unique_field", "missing"], ["timeout", 0], ["timeout", -1],
      ["timeout", "5"], ["timeout", Float::NAN]
    ]

    invalid_values.each do |key, value|
      settings = @settings.merge(key => value)
      assert_raises(ArgumentError, "Expected invalid #{key} to be rejected") do
        WebDataCollector::DatabaseSettings.validate!(settings, @fields)
      end
    end
  end

  def test_mongodb_rejects_reserved_id_field
    assert_raises(ArgumentError) do
      WebDataCollector::DatabaseSettings.validate!(
        @settings, @fields.merge("_id" => {})
      )
    end
  end

  def test_mongodb_uri_can_be_read_from_environment
    variable = "WEB_DATA_COLLECTOR_TEST_URI"
    previous = ENV[variable]
    ENV[variable] = "mongodb://127.0.0.1:27019"
    settings = @settings.reject { |key, _value| key == "uri" }
    settings["uri_env"] = variable

    assert WebDataCollector::DatabaseSettings.validate!(settings, @fields)
    assert_equal ENV[variable], WebDataCollector::DatabaseSettings.mongodb_uri(settings)
  ensure
    ENV[variable] = previous
  end

  def test_missing_environment_variable_is_rejected
    variable = "WEB_DATA_COLLECTOR_MISSING_TEST_URI"
    previous = ENV.delete(variable)

    assert_raises(ArgumentError) do
      WebDataCollector::DatabaseSettings.validate!(
        @settings.merge("uri_env" => variable), @fields
      )
    end
  ensure
    ENV[variable] = previous
  end

  def test_sqlite_settings_and_unsupported_adapters
    settings = {
      "adapter" => "sqlite", "path" => "data/movies.sqlite3",
      "table" => "movies", "unique_field" => "url"
    }

    assert WebDataCollector::DatabaseSettings.validate!(settings, @fields)
    [nil, "", 123].each do |path|
      assert_raises(ArgumentError) do
        WebDataCollector::DatabaseSettings.validate!(settings.merge("path" => path), @fields)
      end
    end
    assert_raises(ArgumentError) do
      WebDataCollector::DatabaseSettings.validate!(settings.merge("adapter" => "unknown"), @fields)
    end
  end
end
