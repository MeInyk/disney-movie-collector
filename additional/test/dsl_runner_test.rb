require "./test/test_helper"
require "minitest/mock"
require "json"
require "csv"
require "yaml"
require "fileutils"
require "zip"

class DslRunnerTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir

    @pipeline = WebDataCollector::Dsl::Pipeline.new(
      "Runner Test"
    )

    @pipeline.source("https://example.com/movies")
    @pipeline.extract("table.wikitable")

    @pipeline.field :title, selector: "th"
    @pipeline.field :url,
                    selector: "th a",
                    attribute: "href",
                    type: :url

    @pipeline.filter do |movie|
      movie.title == "Frozen"
    end

    @database_path = File.join(@directory, "movies.sqlite3")
    @json_path = File.join(@directory, "movies.json")
    @csv_path = File.join(@directory, "movies.csv")
    @yaml_path = File.join(@directory, "movies.yaml")
    @log_path = File.join(@directory, "dsl.log")

    @pipeline.save_to(
      :sqlite,
      path: @database_path,
      table: "movies",
      unique_field: :url
    )

    @pipeline.export(:json, path: @json_path)
    @pipeline.export(:csv, path: @csv_path)
    @pipeline.export(:yaml, path: @yaml_path)
    @archive_path = File.join(@directory, "movies.zip")
    @pipeline.archive(path: @archive_path)

    @pipeline.settings["logging"]["path"] = @log_path

    @collection = WebDataCollector::ItemCollection.new

    %w[Frozen Moana].each do |title|
      @collection.add(
        WebDataCollector::Item.new(
          %w[title url],
          {
            title: title,
            url: "https://example.com/#{title.downcase}"
          }
        )
      )
    end
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_pipeline_execution
    parser = Minitest::Mock.new
    parser.expect(:parse, @collection)

    WebDataCollector::SimpleWebsiteParser.stub(:new, parser) do
      capture_io do
        WebDataCollector::Dsl::Runner.new(@pipeline).run
      end
    end

    parser.verify

    assert File.exist?(@database_path)
    assert File.exist?(@json_path)
    assert File.exist?(@csv_path)
    assert File.exist?(@yaml_path)
    assert File.exist?(@log_path)

    json = JSON.parse(File.read(@json_path))
    csv = CSV.read(@csv_path, headers: true)
    yaml = YAML.safe_load_file(@yaml_path)

    assert_equal 1, json.size
    assert_equal "Frozen", json.first["title"]

    assert_equal 1, csv.size
    assert_equal "Frozen", csv.first["title"]

    assert_equal json, yaml
    Zip::File.open(@archive_path) do |zip|
      assert_equal %w[exports/movies.csv exports/movies.json exports/movies.yaml], zip.entries.map(&:name).sort
    end

    database = SQLite3::Database.new(@database_path)

    begin
      assert_equal 1, database.get_first_value(
        "SELECT COUNT(*) FROM movies"
      )
    ensure
      database.close
    end
  end

  def test_filtering_out_all_records_is_a_successful_empty_result
    @pipeline.filter { false }
    parser = Minitest::Mock.new
    parser.expect(:parse, @collection)
    stdout = nil
    WebDataCollector::SimpleWebsiteParser.stub(:new, parser) do
      stdout, = capture_io { WebDataCollector::Dsl::Runner.new(@pipeline).run }
    end
    parser.verify
    assert_includes stdout, "Filtered records: 0"
    assert_equal [], JSON.parse(File.read(@json_path))
    assert_equal [], YAML.safe_load_file(@yaml_path)
    assert_equal 0, CSV.read(@csv_path, headers: true).size
    assert_equal 2, @collection.size
    assert File.file?(@archive_path)
  end
end
