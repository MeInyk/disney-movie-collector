require "./test/test_helper"
require "fileutils"

class AppLoggerTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @path = File.join(@directory, "nested", "application.log")
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_level_filtering_unicode_and_timestamped_severity
    logger = WebDataCollector::AppLogger.create(application: { "log_level" => "warn" }, logging: { "path" => @path })
    logger.debug("Filtered debug")
    logger.info("Filtered info")
    logger.warn("Відсутнє поле режисера")
    logger.error("Database unavailable")
    logger.close
    text = File.read(@path, encoding: "UTF-8")
    refute_includes text, "Filtered"
    assert_match(/\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} \[WARN\] Відсутнє поле режисера/, text)
    assert_includes text, "[ERROR] Database unavailable"
  end

  def test_reopening_the_logger_appends_previous_runs
    config = { application: { "log_level" => "debug" }, logging: { "path" => @path } }
    logger = WebDataCollector::AppLogger.create(config)
    logger.debug("First run")
    logger.close
    logger = WebDataCollector::AppLogger.create(config)
    logger.info("Second run")
    logger.close
    text = File.read(@path)
    assert_includes text, "[DEBUG] First run"
    assert_includes text, "[INFO] Second run"
  end
end
