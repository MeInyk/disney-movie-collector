require "./test/test_helper"

class ConfiguratorTest < Minitest::Test
  def setup
    @config = WebDataCollector::Configurator.new(
      "config/settings.yml"
    )
  end

  def test_application_name
    assert_equal(
      "Disney Movie Collector",
      @config[:application]["name"]
    )
  end

  def test_source_url
    assert_equal(
      "https://en.wikipedia.org/wiki/List_of_Walt_Disney_Animation_Studios_films",
      @config[:source]["url"]
    )
  end

  def test_fields
    expected = %w[
      title release_date directors writers
      based_on producers composers url
    ]

    assert_equal expected.sort,
                 @config[:source]["fields"].keys.sort
  end

  def test_database_adapter
    assert_equal "sqlite", @config[:database]["adapter"]
  end

  def test_output_formats
    assert_equal ["csv", "json", "yaml"],
                 @config[:output]["formats"].sort
  end

  def test_invalid_configuration
    Dir.mktmpdir do |directory|
      path = File.join(directory, "invalid.yml")

      File.write(path, "application: {}")

      assert_raises(ArgumentError) do
        WebDataCollector::Configurator.new(path)
      end
    end
  end
end
