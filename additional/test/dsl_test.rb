require "./test/test_helper"

class DslTest < Minitest::Test
  def setup
    @pipeline = WebDataCollector::Dsl::Pipeline.new(
      "Disney Test Pipeline"
    )

    @pipeline.source("https://example.com/movies")

    @pipeline.extract(
      "table.wikitable",
      index: 0,
      rows: "tr"
    )

    @pipeline.field(
      :title,
      selector: "th:nth-child(1)"
    )

    @pipeline.field(
      :url,
      selector: "th:nth-child(1) a",
      attribute: "href",
      type: :url
    )

    @pipeline.filter do |movie|
      !movie.title.to_s.empty?
    end

    @pipeline.save_to(
      :sqlite,
      path: "data/test.sqlite3",
      table: "movies",
      unique_field: :url
    )

    @pipeline.export(
      :json,
      path: "output/test.json"
    )
  end

  def test_pipeline_name
    assert_equal "Disney Test Pipeline", @pipeline.name
  end

  def test_source_configuration
    assert_equal "https://example.com/movies",
                 @pipeline.settings["source"]["url"]
  end

  def test_field_configuration
    fields = @pipeline.settings["source"]["fields"]

    assert_equal "th:nth-child(1)", fields["title"]["selector"]
    assert_equal "url", fields["url"]["type"]
  end

  def test_filter_registration
    assert_equal 1, @pipeline.filters.size
  end

  def test_database_configuration
    database = @pipeline.settings["database"]

    assert_equal "sqlite", database["adapter"]
    assert_equal "url", database["unique_field"]
  end

  def test_export_configuration
    assert_equal "json", @pipeline.exports.first[:format]
    assert_equal "output/test.json", @pipeline.exports.first[:path]
  end

  def test_valid_pipeline
    assert WebDataCollector::Dsl::Validator.validate!(@pipeline)
  end

  def test_archive_configuration_and_validation
    @pipeline.archive(path: "output/movies.zip")

    assert_equal({ "enabled" => true, "path" => "output/movies.zip" }, @pipeline.settings["archive"])
    assert WebDataCollector::Dsl::Validator.validate!(@pipeline)
    @pipeline.archive(path: "output/invalid.txt")
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(@pipeline) }
  end

  def test_invalid_url
    @pipeline.source("invalid-url")

    assert_raises(ArgumentError) do
      WebDataCollector::Dsl::Validator.validate!(@pipeline)
    end
  end

  def test_invalid_selector
    @pipeline.extract("")

    assert_raises(ArgumentError) do
      WebDataCollector::Dsl::Validator.validate!(@pipeline)
    end
  end

  def test_invalid_export_format
    @pipeline.export(:xml, path: "output/test.xml")

    assert_raises(ArgumentError) do
      WebDataCollector::Dsl::Validator.validate!(@pipeline)
    end
  end
end
