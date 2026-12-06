require "./test/test_helper"
require "json"
require "csv"
require "yaml"

class ExportersTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @fields = %w[title release_date url]
    @collection = WebDataCollector::ItemCollection.new

    @collection.add(
      WebDataCollector::Item.new(
        @fields,
        {
          title: "Frozen",
          release_date: "2013",
          url: "https://example.com/frozen"
        }
      )
    )

    @collection.add(
      WebDataCollector::Item.new(
        @fields,
        {
          title: "Moana",
          release_date: "2016",
          url: "https://example.com/moana"
        }
      )
    )

    @json_path = File.join(@directory, "movies.json")
    @csv_path = File.join(@directory, "movies.csv")
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_json_file_creation
    exporter = WebDataCollector::Exporters::JsonExporter.new
    exporter.export(@collection, @json_path)

    assert File.exist?(@json_path)
  end

  def test_json_content
    exporter = WebDataCollector::Exporters::JsonExporter.new
    exporter.export(@collection, @json_path)

    data = JSON.parse(File.read(@json_path))

    assert_equal 2, data.size
    assert_equal "Frozen", data.first["title"]
    assert_equal "2013", data.first["release_date"]
  end

  def test_csv_file_creation
    exporter = WebDataCollector::Exporters::CsvExporter.new
    exporter.export(@collection, @csv_path)

    assert File.exist?(@csv_path)
  end

  def test_csv_headers
    exporter = WebDataCollector::Exporters::CsvExporter.new
    exporter.export(@collection, @csv_path)

    data = CSV.read(@csv_path, headers: true)

    assert_equal @fields, data.headers
  end

  def test_csv_content
    exporter = WebDataCollector::Exporters::CsvExporter.new
    exporter.export(@collection, @csv_path)

    data = CSV.read(@csv_path, headers: true)

    assert_equal 2, data.size
    assert_equal "Frozen", data.first["title"]
    assert_equal "2013", data.first["release_date"]
  end

  def test_yaml_round_trip_preserves_unicode_and_scalar_types
    fields = %w[title year rating url]
    collection = WebDataCollector::ItemCollection.new
    collection.add(
      WebDataCollector::Item.new(
        fields,
        title: "Мавка: Лісова пісня #1", year: 2023, rating: 7.5, url: nil
      )
    )
    collection.add(
      WebDataCollector::Item.new(
        fields,
        title: "true", year: nil, rating: 0.0, url: "https://example.com/movie"
      )
    )
    path = File.join(@directory, "nested", "movies.yaml")

    result = WebDataCollector::Exporters::YamlExporter.new.export(collection, path)

    assert_equal path, result
    assert_equal(
      [
        {
          "title" => "Мавка: Лісова пісня #1",
          "year" => 2023,
          "rating" => 7.5,
          "url" => nil
        },
        {
          "title" => "true",
          "year" => nil,
          "rating" => 0.0,
          "url" => "https://example.com/movie"
        }
      ],
      YAML.safe_load_file(path)
    )
  end

  def test_yaml_export_of_empty_collection
    path = File.join(@directory, "empty.yaml")
    collection = WebDataCollector::ItemCollection.new

    WebDataCollector::Exporters::YamlExporter.new.export(collection, path)

    assert_equal [], YAML.safe_load_file(path)
  end

  def test_json_preserves_unicode_quotes_numbers_and_null
    collection = WebDataCollector::ItemCollection.new
    collection.add(WebDataCollector::Item.new(%w[title rating count note],
                                            title: "Мавка, \"Лісова пісня\"\nДругий рядок", rating: 7.5, count: 2, note: nil))
    assert_equal @json_path, WebDataCollector::Exporters::JsonExporter.new.export(collection, @json_path)
    assert_equal collection.to_a.map { |record| record.transform_keys(&:to_s) }, JSON.parse(File.read(@json_path, encoding: "UTF-8"))
  end

  def test_csv_round_trip_quotes_commas_newlines_empty_strings_and_union_of_fields
    collection = WebDataCollector::ItemCollection.new
    collection.add(WebDataCollector::Item.new(%w[title note], title: "Мавка, \"Лісова пісня\"\nДругий рядок", note: nil))
    collection.add(WebDataCollector::Item.new(%w[title rating], title: "", rating: 7.5))
    assert_equal @csv_path, WebDataCollector::Exporters::CsvExporter.new.export(collection, @csv_path)
    rows = CSV.read(@csv_path, headers: true, encoding: "UTF-8")
    assert_equal %w[title note rating], rows.headers
    assert_equal collection.first.title, rows.first["title"]
    assert_nil rows.first["note"]
    assert_equal "", rows[1]["title"]
    assert_equal "7.5", rows[1]["rating"]
  end

  def test_empty_json_and_csv_collections_produce_readable_files
    empty = WebDataCollector::ItemCollection.new
    WebDataCollector::Exporters::JsonExporter.new.export(empty, @json_path)
    WebDataCollector::Exporters::CsvExporter.new.export(empty, @csv_path)
    assert_equal [], JSON.parse(File.read(@json_path))
    assert_equal 0, CSV.read(@csv_path, headers: true).size
  end

  def test_filesystem_errors_are_propagated_without_changing_other_files
    blocker = File.join(@directory, "blocked")
    File.binwrite(blocker, "Original content")
    [WebDataCollector::Exporters::JsonExporter, WebDataCollector::Exporters::CsvExporter,
     WebDataCollector::Exporters::YamlExporter].each do |type|
      assert_raises(SystemCallError) { type.new.export(@collection, File.join(blocker, "result")) }
      assert_equal "Original content", File.binread(blocker)
    end
  end
end
