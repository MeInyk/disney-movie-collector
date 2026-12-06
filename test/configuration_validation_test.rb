require "./test/test_helper"
require "minitest/mock"
require "yaml"
require "fileutils"

class ConfigurationValidationTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["database"]["path"] = File.join(@directory, "data", "movies.sqlite3")
    @settings["output"]["directory"] = File.join(@directory, "output")
    @settings["logging"]["path"] = File.join(@directory, "logs", "application.log")
    @settings["archive"]["path"] = File.join(@directory, "output", "movies.zip")
    @settings["images"]["enabled"] = false
    @config_path = File.join(@directory, "settings.yml")
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_invalid_structure_and_unknown_parameters_are_rejected_by_both_interfaces
    [nil, [], "not a mapping"].each { |value| reject_both(value) }
    %w[application source database output logging].each { |key| reject_both(copy.merge(key => [])) }
    reject_both(copy.merge("soruce" => {}))
    reject_change("application", "verbosity", "info")
    reject_change("source", "timout", 10)
    reject_change("database", "adaptor", "sqlite")
    reject_change("output", "format", "json")
    reject_change("logging", "file", "logs/other.log")
    reject_change("archive", "enable", true)
  end

  def test_application_name_and_log_level_are_validated
    [nil, "", 10, "bad\nname"].each { |value| reject_change("application", "name", value) }
    [nil, "verbose", 1].each { |value| reject_change("application", "log_level", value) }
  end

  def test_source_url_and_request_settings_are_validated
    [nil, 123, "", "ftp://example.test", "http://", "http://example.test:99999"].each do |value|
      reject_change("source", "url", value)
    end
    [nil, 0, -1, "15", Float::NAN, Float::INFINITY].each { |value| reject_change("source", "timeout", value) }
    [nil, "", 123, "agent\r\nHeader: bad"].each { |value| reject_change("source", "user_agent", value) }
  end

  def test_all_css_selectors_and_table_indices_are_validated
    %w[table_selector row_selector].each do |key|
      [nil, "", "[", 123].each { |value| reject_change("source", key, value) }
    end
    [nil, -1, 0.5, "0"].each { |value| reject_change("source", "table_index", value) }
    %w[selector type attribute].each do |key|
      invalid = copy
      invalid["source"]["fields"]["release_date"][key] = { "selector" => "[", "type" => "date", "attribute" => "bad name" }.fetch(key)
      reject_both(invalid)
    end
  end

  def test_fields_have_the_expected_shape_and_required_types
    [nil, [], {}, { "title" => "wrong" }].each { |value| reject_change("source", "fields", value) }
    %w[title url].each do |name|
      invalid = copy
      invalid["source"]["fields"].delete(name)
      reject_both(invalid)
    end
    reject_field("title", "type", "integer")
    reject_field("url", "type", "string")
    reject_field("title", "required", true)
    reject_field("title", "attribute", 123)
  end

  def test_field_names_cannot_override_model_methods_or_database_internal_ids
    %w[bad-name hash to_h class send freeze initialize compare_by id ID].each do |name|
      invalid = copy
      invalid["source"]["fields"][name] = { "selector" => "td", "type" => "string" }
      reject_both(invalid)
    end
    invalid = copy
    invalid["source"]["fields"]["Title"] = { "selector" => "td", "type" => "string" }
    reject_both(invalid)
    reject_change("database", "table", "sqlite_private")
  end

  def test_export_formats_and_output_directory_are_validated
    [nil, [], "json", ["xml"], ["json", "json"]].each do |formats|
      invalid = copy
      invalid["output"]["formats"] = formats
      write_config(invalid)
      assert_raises(ArgumentError) { WebDataCollector::Configurator.new(@config_path) }
    end
    [nil, "", 123, "bad\0path"].each { |value| reject_change("output", "directory", value) }
  end

  def test_file_paths_reject_existing_directories_and_blocked_parents
    reject_change("logging", "path", @directory)
    reject_change("database", "path", @directory)
    reject_change("archive", "path", @directory + "/bad\0file.zip")
    blocker = File.join(@directory, "blocker")
    File.binwrite(blocker, "Keep me")
    reject_change("output", "directory", blocker)
    reject_change("output", "directory", File.join(blocker, "nested"))
    reject_change("logging", "path", File.join(blocker, "application.log"))
    reject_change("archive", "path", File.join(blocker, "movies.zip"))
    assert_equal "Keep me", File.binread(blocker)
    if File::ALT_SEPARATOR
      %w[bad?file.json CON.txt trailing.].each do |name|
        reject_change("logging", "path", File.join(@directory, name))
      end
    end
  end

  def test_file_collisions_are_rejected_without_overwriting_existing_files
    target = File.join(@settings["output"]["directory"], "movies.json")
    FileUtils.mkdir_p(File.dirname(target))
    File.binwrite(target, "Original export")
    reject_change("logging", "path", target)
    reject_change("database", "path", target)
    reject_change("logging", "path", @settings["archive"]["path"])
    reject_change("logging", "path", File.join(target, "nested.log"))
    reject_change("database", "path", @settings["output"]["directory"])
    assert_equal "Original export", File.binread(target)
    invalid = copy
    invalid["logging"]["path"] = @config_path
    write_config(invalid)
    original = File.binread(@config_path)
    assert_raises(ArgumentError) { WebDataCollector::Configurator.new(@config_path) }
    assert_equal original, File.binread(@config_path)
    if File::ALT_SEPARATOR
      reject_change("logging", "path", target.upcase)
    end
  end

  def test_dsl_export_paths_filters_and_definitions_are_validated
    [nil, [], [nil], [{ format: "json", path: 123 }]].each do |exports|
      definition = pipeline(copy)
      definition.instance_variable_set(:@exports, exports)
      assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(definition) }
    end
    definition = pipeline(copy)
    definition.exports[1][:path] = definition.exports[0][:path]
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(definition) }
    definition = pipeline(copy)
    definition.filters << "not a block"
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(definition) }
    definition = pipeline(copy)
    definition.settings["output"]["formats"] = ["json"]
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(definition) }
  end

  def test_image_manifest_and_optional_field_types_are_validated_before_downloading
    invalid = copy
    invalid["images"]["enabled"] = true
    invalid["images"]["directory"] = File.join(@directory, "images")
    invalid["images"]["url_field"] = false
    reject_both(invalid)
    invalid["images"].delete("url_field")
    FileUtils.mkdir_p(File.join(invalid["images"]["directory"], "manifest.json"))
    reject_both(invalid)
  end

  def test_dsl_rejects_duplicate_fields_and_malformed_smtp_at_declaration
    definition = WebDataCollector::Dsl::Pipeline.new("Duplicates")
    definition.field(:title, selector: "th")
    assert_raises(ArgumentError) { definition.field("title", selector: "td") }
    assert_raises(ArgumentError) { definition.field(:to_h, selector: "td") }
    assert_raises(ArgumentError) do
      definition.email_archive(to: "student@example.test", from: "collector@example.test", subject: "Test", smtp: nil)
    end
  end

  def test_invalid_configuration_stops_engine_and_dsl_before_all_side_effects
    invalid = copy
    invalid["source"]["timeout"] = 0
    write_config(invalid)
    WebDataCollector::SimpleWebsiteParser.stub(:new, ->(*) { flunk "Parser must not start" }) do
      WebDataCollector::AppLogger.stub(:create, ->(*) { flunk "Logger must not create files" }) do
        WebDataCollector::DatabaseFactory.stub(:build, ->(*) { flunk "Database must not open" }) do
          assert_raises(ArgumentError) { WebDataCollector::Engine.new(@config_path).run }
          runner = WebDataCollector::Dsl::Runner.new(pipeline(invalid))
          assert_raises(ArgumentError) { runner.run }
        end
      end
    end
    assert_equal ["settings.yml"], Dir.children(@directory)
  end

  def test_yaml_rejects_duplicate_keys_multiple_documents_and_unsafe_objects
    ["application: {}\napplication: {}\n", "source:\n  timeout: 15\n  timeout: 10\n"].each do |content|
      File.write(@config_path, content)
      error = assert_raises(ArgumentError) { WebDataCollector::Configurator.new(@config_path) }
      assert_includes error.message, "Duplicate YAML key"
    end
    ["---\napplication: {}\n---\napplication: {}\n", "--- !ruby/object:Object {}\n", "source: [\n", ""].each do |content|
      File.write(@config_path, content)
      assert_raises(ArgumentError) { WebDataCollector::Configurator.new(@config_path) }
    end
    assert_raises(ArgumentError) { WebDataCollector::Configurator.new(nil) }
    assert_raises(ArgumentError) { WebDataCollector::Configurator.new(@directory) }
  end

  def test_valid_configuration_normalizes_default_types_without_creating_output
    settings = copy
    settings["source"]["fields"]["release_date"].delete("type")
    %w[images archive delivery].each { |section| settings.delete(section) }
    write_config(settings)
    config = WebDataCollector::Configurator.new(@config_path)
    assert_equal "string", config[:source]["fields"]["release_date"]["type"]
    assert_equal false, config[:images]["enabled"]
    assert WebDataCollector::Dsl::Validator.validate!(pipeline(settings))
    assert_equal ["settings.yml"], Dir.children(@directory)
  end

  def test_repeated_dsl_export_format_is_allowed_when_paths_differ
    definition = pipeline(copy)
    definition.export(:json, path: File.join(@directory, "another.json"))
    assert WebDataCollector::Dsl::Validator.validate!(definition)
  end

  def test_direct_item_creation_cannot_replace_its_own_methods
    %w[hash to_h class send initialize compare_by].each do |name|
      assert_raises(ArgumentError) { WebDataCollector::Item.new([name]) }
    end
    assert_raises(ArgumentError) { WebDataCollector::Item.new(["title", :title]) }
    item = WebDataCollector::Item.new(%w[name price], name: "Book", price: 2)
    assert_equal "Book", item.name
    assert_equal 2, item.price
  end

  def test_sqlite_keywords_are_supported_as_quoted_table_and_column_names
    settings = copy
    settings["database"]["table"] = "group"
    settings["source"]["fields"]["order"] = { "selector" => "td", "type" => "integer" }
    assert WebDataCollector::ConfigurationValidator.validate!(settings)
    database = WebDataCollector::DatabaseConnector.new(settings.transform_keys(&:to_sym))
    collection = WebDataCollector::ItemCollection.new
    collection.add(WebDataCollector::Item.new(settings["source"]["fields"].keys,
                                            title: "O'Brien", url: "https://example.test/movie", order: 2))
    assert_equal 1, database.save(collection)
    assert_equal 0, database.save(collection)
    assert_equal 1, database.count
    assert_equal 2, database.all.first[:order]
    assert_equal "O'Brien", database.all.first.title
  ensure
    database&.close
  end

  private

  def copy
    Marshal.load(Marshal.dump(@settings))
  end

  def write_config(settings)
    File.write(@config_path, YAML.dump(settings))
  end

  def pipeline(settings)
    WebDataCollector::Dsl::Pipeline.new("Validation test").tap do |definition|
      definition.instance_variable_set(:@settings, Marshal.load(Marshal.dump(settings)))
      exports = @settings["output"]["formats"].map do |format|
        { format: format, path: File.join(@settings["output"]["directory"], "movies.#{format}") }
      end
      definition.exports.replace(exports)
    end
  end

  def reject_both(settings, label = "configuration")
    write_config(settings)
    assert_raises(ArgumentError, "YAML: #{label}") { WebDataCollector::Configurator.new(@config_path) }
    assert_raises(ArgumentError, "DSL: #{label}") { WebDataCollector::Dsl::Validator.validate!(pipeline(settings)) }
  end

  def reject_change(section, key, value)
    invalid = copy
    invalid[section][key] = value
    reject_both(invalid, "#{section}.#{key}=#{value.inspect}")
  end

  def reject_field(name, key, value)
    invalid = copy
    invalid["source"]["fields"][name][key] = value
    reject_both(invalid)
  end
end
