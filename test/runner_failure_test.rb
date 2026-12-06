require "./test/test_helper"
require "minitest/mock"
require "yaml"
require "fileutils"

class RunnerFailureTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["database"]["path"] = File.join(@directory, "movies.sqlite3")
    @settings["output"]["directory"] = File.join(@directory, "output")
    @settings["logging"]["path"] = File.join(@directory, "application.log")
    @settings["images"]["enabled"] = false
    @settings["archive"]["path"] = File.join(@directory, "movies.zip")
    @config_path = File.join(@directory, "settings.yml")
    File.write(@config_path, YAML.dump(@settings))
    @collection = WebDataCollector::FakeDataGenerator.new(@settings["source"]["fields"].keys).generate(2)
    @closed = []
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_engine_closes_database_and_logger_and_reports_export_failure
    with_export_failure do
      error = assert_raises(IOError) { WebDataCollector::Engine.new(@config_path).run(collection: @collection) }
      assert_equal "Simulated export failure", error.message
    end
    assert_equal %i[database logger], @closed
    log = File.read(@settings["logging"]["path"])
    assert_includes log, "Application error: Simulated export failure"
    refute_includes log, "completed successfully"
    refute File.exist?(@settings["archive"]["path"])
  end

  def test_dsl_closes_database_and_logger_and_reports_export_failure
    pipeline = WebDataCollector::Dsl::Pipeline.new("Export failure")
    pipeline.settings.replace(Marshal.load(Marshal.dump(@settings)))
    @settings["output"]["formats"].each do |format|
      pipeline.exports << { format: format, path: File.join(@settings["output"]["directory"], "movies.#{format}") }
    end
    parser = Minitest::Mock.new
    parser.expect(:parse, @collection)
    with_export_failure do
      WebDataCollector::SimpleWebsiteParser.stub(:new, parser) do
        assert_raises(IOError) { WebDataCollector::Dsl::Runner.new(pipeline).run }
      end
    end
    parser.verify
    assert_equal %i[database logger], @closed
    log = File.read(@settings["logging"]["path"])
    assert_includes log, "DSL pipeline error: Simulated export failure"
    refute_includes log, "completed successfully"
    refute File.exist?(@settings["archive"]["path"])
  end

  private

  def with_export_failure
    original_factory = WebDataCollector::DatabaseFactory.method(:build)
    original_logger = WebDataCollector::AppLogger.method(:create)
    closed = @closed
    build = lambda do |*args|
      database = original_factory.call(*args)
      original_close = database.method(:close)
      database.define_singleton_method(:close) { original_close.call; closed << :database }
      database
    end
    create_logger = lambda do |*args|
      logger = original_logger.call(*args)
      original_close = logger.method(:close)
      logger.define_singleton_method(:close) { original_close.call; closed << :logger }
      logger
    end
    exporter = Object.new
    exporter.define_singleton_method(:export) { |*_args| raise IOError, "Simulated export failure" }
    WebDataCollector::DatabaseFactory.stub(:build, build) do
      WebDataCollector::AppLogger.stub(:create, create_logger) do
        WebDataCollector::Exporters::JsonExporter.stub(:new, exporter) { yield }
      end
    end
  end
end
