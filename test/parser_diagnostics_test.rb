require "./test/test_helper"
require "minitest/mock"
require "mechanize"
require "logger"
require "stringio"
require "yaml"

class ParserDiagnosticsTest < Minitest::Test
  def setup
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["source"]["url"] = "https://example.test/movies"
    @settings["source"]["fields"] = {
      "title" => { "selector" => "th:nth-child(1)", "type" => "string" },
      "url" => { "selector" => "th:nth-child(1) a", "attribute" => "href", "type" => "url" }
    }
    @log = StringIO.new
    @parser = WebDataCollector::SimpleWebsiteParser.new(@settings.transform_keys(&:to_sym), Logger.new(@log))
  end

  def test_headers_are_ignored_without_false_warnings_and_diagnostics_are_snapshots
    collection = parse(table(valid_row("One", "/one"), valid_row("Two", "/two")))

    assert_equal %w[One Two], collection.map(&:title)
    assert_equal({ rows: 3, header_rows: 1, data_rows: 2, parsed: 2, skipped: 0, warnings: 0,
                   field_warnings: {} }, @parser.diagnostics)
    refute_includes @log.string, "WARN"
    @parser.diagnostics[:field_warnings]["title"] = 100
    assert_empty @parser.diagnostics[:field_warnings]
    assert_includes @log.string, "Parser summary: rows=3"
  end

  def test_missing_optional_fields_keep_records_and_warn_about_possible_structure_changes
    @settings["source"]["fields"]["director"] = { "selector" => ".director", "type" => "string" }
    collection = parse(table(valid_row("One", "/one"), valid_row("Two", "/two")))

    assert_equal 2, collection.size
    assert_equal [nil, nil], collection.map(&:director)
    assert_equal 2, @parser.diagnostics[:warnings]
    assert_equal({ "director" => 2 }, @parser.diagnostics[:field_warnings])
    assert_includes @log.string, "Row 2, field director: element not found (selector: .director)"
    assert_includes @log.string, "Field director could not be extracted from any data row"
  end

  def test_missing_and_blank_html_attributes_are_reported_and_only_affected_rows_are_skipped
    collection = parse(table('<tr><th><a>Missing href</a></th></tr>',
                             '<tr><th><a href="  ">Blank href</a></th></tr>', valid_row("Good", "/good")))

    assert_equal ["Good"], collection.map(&:title)
    assert_equal 2, @parser.diagnostics[:skipped]
    assert_equal 2, @parser.diagnostics[:warnings]
    assert_includes @log.string, "Row 2, field url: HTML attribute href is missing"
    assert_includes @log.string, "Row 3, field url: value is empty"
    assert_includes @log.string, "Skipped row 2: required fields unavailable: url"
  end

  def test_missing_or_blank_title_is_reported_without_discarding_other_records
    collection = parse(table('<tr><th><a href="/blank"> </a></th><td>1</td></tr>',
                             '<tr><td>No title cell</td></tr>', valid_row("Good", "/good")))

    assert_equal ["Good"], collection.map(&:title)
    assert_equal 2, @parser.diagnostics[:skipped]
    assert_includes @log.string, "field title: value is empty"
    assert_includes @log.string, "field title: element not found"
  end

  def test_invalid_numbers_become_nil_with_warnings_instead_of_silent_zero_or_truncation
    @settings["source"]["fields"].merge!(
      "rating" => { "selector" => "td:nth-child(2)", "type" => "integer" },
      "price" => { "selector" => "td:nth-child(3)", "type" => "float" }
    )
    collection = parse(table(valid_row("Invalid", "/bad", "<td>12abc</td><td>1.2wrong</td>"),
                             valid_row("Good", "/good", "<td>2</td><td>10.5</td>"),
                             valid_row("Infinite", "/infinite", "<td>3</td><td>1e9999</td>")))

    assert_equal [nil, 2, 3], collection.map(&:rating)
    assert_equal [nil, 10.5, nil], collection.map(&:price)
    assert_equal 3, @parser.diagnostics[:warnings]
    assert_includes @log.string, "invalid integer value"
    assert_includes @log.string, "invalid float value"
    assert_includes @log.string, "number must be finite"
  end

  def test_invalid_and_non_http_urls_are_reported_and_relative_urls_are_resolved
    rows = ["javascript:alert(1)", "mailto:me@example.test", "http://example.test:99999", "http://bad host"].map do |url|
      valid_row("Bad", url)
    end
    collection = parse(table(*rows, valid_row("Good", " /good ")))

    assert_equal ["https://example.test/good"], collection.map(&:url)
    assert_equal 4, @parser.diagnostics[:skipped]
    assert_equal 4, @parser.diagnostics[:warnings]
  end

  def test_missing_table_and_wrong_index_have_actionable_errors
    error = assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { parse("<p>Page layout changed</p>") }
    assert_includes error.message, "source.table_selector"
    assert_includes error.message, "matched 0 tables"
    @settings["source"]["table_index"] = 5
    error = assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { parse(table(valid_row("One", "/one"))) }
    assert_includes error.message, "source.table_index"
    assert_includes error.message, "matched 1 tables"
    assert_includes @log.string, "Parsing error:"
    assert_includes @log.string, "table_selector=\"table.wikitable\""
  end

  def test_missing_rows_and_header_only_pages_are_not_reported_as_success
    @settings["source"]["row_selector"] = "tr.changed-layout"
    error = assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { parse(table(valid_row("One", "/one"))) }
    assert_includes error.message, "source.row_selector"
    @settings["source"]["row_selector"] = "tr"
    assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) do
      parse('<table class="wikitable"><thead><tr><th><a href="/help">Title</a></th></tr></thead></table>')
    end
    assert_equal 1, @parser.diagnostics[:header_rows]
    assert_equal 0, @parser.diagnostics[:warnings]
    assert_equal 0, @parser.diagnostics[:data_rows]
  end

  def test_all_invalid_records_produce_a_controlled_error_with_summary
    @settings["source"]["fields"]["url"]["selector"] = ".old-url-selector"
    error = assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) do
      parse(table(valid_row("One", "/one"), valid_row("Two", "/two")))
    end

    assert_includes error.message, "No valid records"
    assert_equal 2, @parser.diagnostics[:skipped]
    assert_equal 0, @parser.diagnostics[:parsed]
    assert_includes @log.string, "data_rows=2, parsed=0, skipped=2, field_warnings=2"
  end

  def test_non_html_responses_have_a_controlled_error
    agent = Mechanize.new
    agent.stub(:get, Object.new) do
      Mechanize.stub(:new, agent) do
        error = assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { @parser.parse }
        assert_includes error.message, "did not return an HTML page"
      end
    end
  end

  def test_diagnostics_are_reset_when_the_same_parser_is_run_again
    parse(table('<tr><th><a>No URL</a></th></tr>', valid_row("Good", "/good")))
    assert_equal 1, @parser.diagnostics[:warnings]
    parse(table(valid_row("Recovered", "/recovered")))
    assert_equal 0, @parser.diagnostics[:warnings]
    assert_equal 0, @parser.diagnostics[:skipped]
    assert_equal 1, @parser.diagnostics[:parsed]
  end

  private

  def valid_row(title, url, extra_cells = "")
    "<tr><th><a href='#{url}'>#{title}</a></th>#{extra_cells}</tr>"
  end

  def table(*rows)
    '<table class="wikitable"><tr><th>Title</th><th>Rating</th></tr>' + rows.join + "</table>"
  end

  def parse(html)
    agent = Mechanize.new
    page = Mechanize::Page.new(URI(@settings["source"]["url"]), { "content-type" => "text/html; charset=utf-8" }, html, 200, agent)
    agent.stub(:get, page) { Mechanize.stub(:new, agent) { @parser.parse } }
  end
end
