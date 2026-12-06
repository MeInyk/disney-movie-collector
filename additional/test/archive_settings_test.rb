require "./test/test_helper"
require "yaml"
require "fileutils"

class ArchiveSettingsTest < Minitest::Test
  def test_invalid_archive_settings_are_rejected
    [nil, [], {}, { "enabled" => "true" }].each do |settings|
      assert_raises(ArgumentError) { WebDataCollector::ArchiveSettings.validate!(settings) }
    end
    [nil, "", 123, "output/file.json", "bad\0file.zip"].each do |path|
      assert_raises(ArgumentError) do
        WebDataCollector::ArchiveSettings.validate!("enabled" => true, "path" => path)
      end
    end
    assert WebDataCollector::ArchiveSettings.validate!("enabled" => true, "path" => "output/results.ZIP")
    assert WebDataCollector::ArchiveSettings.validate!("enabled" => false)
  end

  def test_existing_directory_is_not_an_archive_path
    Dir.mktmpdir do |directory|
      path = File.join(directory, "results.zip")
      Dir.mkdir(path)

      assert_raises(ArgumentError) do
        WebDataCollector::ArchiveSettings.validate!("enabled" => true, "path" => path)
      end
    end
  end

  def test_yaml_configuration_validates_archive_and_supports_old_configs
    Dir.mktmpdir do |directory|
      settings = YAML.safe_load_file("config/settings.yml")
      settings["archive"] = { "enabled" => true, "path" => "output/invalid.txt" }
      path = File.join(directory, "settings.yml")
      File.write(path, YAML.dump(settings))
      assert_raises(ArgumentError) { WebDataCollector::Configurator.new(path) }

      settings.delete("archive")
      File.write(path, YAML.dump(settings))
      config = WebDataCollector::Configurator.new(path)
      assert_equal false, config[:archive]["enabled"]
    end
  end
end
