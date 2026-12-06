require "./test/test_helper"
require "mechanize"
require "minitest/mock"

class ParserTest < Minitest::Test
  def setup
    @config = WebDataCollector::Configurator.new(
      "config/settings.yml"
    )

    html = File.read("test/fixtures/movies.html")

    @agent = Mechanize.new

    @page = Mechanize::Page.new(
      URI(@config[:source]["url"]),
      { "content-type" => "text/html" },
      html,
      200,
      @agent
    )
  end

  def parse_collection
    @agent.stub(:get, @page) do
      Mechanize.stub(:new, @agent) do
        parser = WebDataCollector::SimpleWebsiteParser.new(
          @config
        )

        parser.parse
      end
    end
  end

  def test_record_count
    collection = parse_collection

    assert_equal 2, collection.size
  end

  def test_titles
    collection = parse_collection

    assert_equal ["Frozen", "Frozen II"],
                 collection.map(&:title)
  end

  def test_release_date
    collection = parse_collection

    assert_equal "November 27, 2013",
                 collection.first.release_date
  end

  def test_absolute_url
    collection = parse_collection

    assert_equal "https://en.wikipedia.org/wiki/Frozen",
                 collection.first.url
  end

  def test_rowspan_processing
    collection = parse_collection

    assert_equal(
      ["Christophe Beck", "Christophe Beck"],
      collection.map(&:composers)
    )
  end

  def test_directors
    collection = parse_collection

    assert_equal "Chris Buck, Jennifer Lee",
                 collection.first.directors
  end
end