require "./test/test_helper"
require "./additional/test/support/image_test_server"
require "fileutils"
require "yaml"
require "json"
require "sqlite3"
require "zip"

class ImagePipelineTest < Minitest::Test
  include ImageTestServer

  def setup
    start_image_server
    @directory = Dir.mktmpdir
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["source"]["url"] = "#{@base_url}/movies"
    @settings["database"]["path"] = File.join(@directory, "movies.sqlite3")
    @settings["output"]["directory"] = File.join(@directory, "output")
    @settings["logging"]["path"] = File.join(@directory, "application.log")
    @settings["images"].merge!("directory" => File.join(@directory, "images"), "delay" => 0)
    @settings["archive"]["path"] = File.join(@directory, "movies.zip")
    @config_path = File.join(@directory, "settings.yml")
    File.write(@config_path, YAML.dump(@settings))
  end

  def teardown
    stop_image_server
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_engine_downloads_images_and_keeps_database_and_exports_working
    output, = capture_io { WebDataCollector::Engine.new(@config_path).run }
    manifest = JSON.parse(File.read(File.join(@directory, "images", "manifest.json")))
    json = JSON.parse(File.read(File.join(@directory, "output", "movies.json")))
    database = SQLite3::Database.new(@settings["database"]["path"])

    assert_equal 2, database.get_first_value("SELECT COUNT(*) FROM movies")
    assert_equal json.map { |item| item["url"] }, manifest["images"].map { |image| image["record_url"] }
    manifest["images"].each { |image| assert_equal IMAGE_BYTES, File.binread(image["path"]) }
    assert_includes output, "Images downloaded: 2"
    assert_equal 2, manifest["summary"]["workers"]
    Zip::File.open(@settings["archive"]["path"]) do |zip|
      assert_equal json, JSON.parse(zip.read("exports/movies.json"))
      archived_manifest = JSON.parse(zip.read("images/manifest.json"))
      archived_manifest["images"].each do |image|
        assert_equal IMAGE_BYTES, zip.read(image["path"])
      end
      assert_equal 6, zip.entries.size
    end
  ensure
    database&.close
  end

  def test_dsl_downloads_only_images_of_records_that_pass_the_filter
    pipeline = WebDataCollector::Dsl::Pipeline.new("Filtered movie images")
    pipeline.source("#{@base_url}/movies")
    pipeline.extract("table.wikitable")
    pipeline.field(:title, selector: "th:nth-child(1)")
    pipeline.field(:url, selector: "th:nth-child(1) a", attribute: "href", type: :url)
    pipeline.filter { |movie| movie.title == "Frozen" }
    pipeline.save_to(:sqlite, path: @settings["database"]["path"], table: "movies", unique_field: :url)
    pipeline.download_images(directory: File.join(@directory, "images"), selector: ".infobox-image img", delay: 0, workers: 3)
    pipeline.export(:yaml, path: File.join(@directory, "filtered.yaml"))
    pipeline.archive(path: File.join(@directory, "filtered.zip"))
    pipeline.settings["logging"]["path"] = @settings["logging"]["path"]

    capture_io { WebDataCollector::Dsl::Runner.new(pipeline).run }

    manifest = JSON.parse(File.read(File.join(@directory, "images", "manifest.json")))
    assert_equal 1, manifest["summary"]["downloaded"]
    assert_equal 1, @requests["/details/frozen"]
    assert_equal 0, @requests["/details/frozen_ii"]
    assert_equal ["Frozen"], YAML.safe_load_file(File.join(@directory, "filtered.yaml")).map { |item| item["title"] }
    Zip::File.open(File.join(@directory, "filtered.zip")) do |zip|
      assert_equal 3, zip.entries.size
      assert_equal ["Frozen"], YAML.safe_load(zip.read("exports/filtered.yaml")).map { |item| item["title"] }
    end
  end
end
