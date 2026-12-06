require "./test/test_helper"
require "yaml"

class ImageSettingsTest < Minitest::Test
  def setup
    @fields = { "title" => {}, "url" => {}, "image_url" => {} }
    @settings = {
      "enabled" => true, "directory" => "output/images", "selector" => ".poster img",
      "page_field" => "url", "attribute" => "src", "timeout" => 15, "delay" => 0.5
    }
  end

  def test_invalid_settings_are_rejected
    invalid_values = [
      ["enabled", "true"], ["directory", ""], ["directory", "bad\0path"],
      ["selector", ""], ["selector", "["], ["page_field", "missing"],
      ["attribute", 123], ["timeout", 0], ["timeout", "15"],
      ["delay", -1], ["delay", Float::NAN], ["url_field", "missing"],
      ["workers", 0], ["workers", -1], ["workers", 33], ["workers", "4"], ["workers", 1.5]
    ]
    invalid_values.each do |key, value|
      assert_raises(ArgumentError, "Expected invalid image #{key} to be rejected") do
        WebDataCollector::ImageSettings.validate!(@settings.merge(key => value), @fields)
      end
    end
  end

  def test_direct_url_mode_and_disabled_mode
    direct = @settings.reject { |key, _value| key == "selector" }.merge("url_field" => "image_url")

    assert WebDataCollector::ImageSettings.validate!(direct, @fields)
    assert WebDataCollector::ImageSettings.validate!({ "enabled" => false }, @fields)
    assert_raises(ArgumentError) do
      WebDataCollector::ImageSettings.validate!(@settings.merge("url_field" => "image_url"), @fields)
    end
  end

  def test_yaml_configuration_validates_image_settings_before_execution
    Dir.mktmpdir do |directory|
      settings = YAML.safe_load_file("config/settings.yml")
      settings["images"]["page_field"] = "missing"
      path = File.join(directory, "settings.yml")
      File.write(path, YAML.dump(settings))

      assert_raises(ArgumentError) { WebDataCollector::Configurator.new(path) }
    end
  end

  def test_dsl_preserves_and_validates_download_options
    pipeline = WebDataCollector::Dsl::Pipeline.new("Images")
    pipeline.source("https://example.com/movies")
    pipeline.extract("table")
    pipeline.field(:title, selector: "th")
    pipeline.field(:url, selector: "a", attribute: "href", type: :url)
    pipeline.save_to(:sqlite, path: "data/movies.sqlite3", table: "movies", unique_field: :url)
    pipeline.export(:json, path: "output/movies.json")
    pipeline.download_images(directory: "output/images", selector: ".poster", delay: 0.1, workers: 3)

    assert WebDataCollector::Dsl::Validator.validate!(pipeline)
    assert_equal 0.1, pipeline.settings["images"]["delay"]
    assert_equal "url", pipeline.settings["images"]["page_field"]
    assert_equal 3, pipeline.settings["images"]["workers"]
    pipeline.settings["images"]["timeout"] = -1
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(pipeline) }
  end
end
