require "./test/test_helper"
require "./additional/test/support/image_test_server"
require "fileutils"
require "yaml"
require "json"
require "sqlite3"
require "mechanize"
require "open3"
require "rbconfig"
require "timeout"

class AsyncExecutionTest < Minitest::Test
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

  def test_engine_runs_in_background_and_rejects_overlapping_runs
    entered = Queue.new
    release = Queue.new
    @image_request_hook = lambda do |request|
      if request.path == "/movies"
        entered << true
        release.pop
      end
    end
    engine = WebDataCollector::Engine.new(@config_path)

    capture_io do
      task = engine.run_async
      Timeout.timeout(5) { entered.pop }
      assert task.running?
      assert_nil task.wait(timeout: 0)
      rejected = engine.run_async
      assert_raises(ThreadError) { rejected.value(timeout: 5) }
      assert_equal :failed, rejected.status
      release << true
      result = task.value(timeout: 5)
      assert_equal ["Frozen", "Frozen II"], result.map(&:title)
    ensure
      release << true
      task&.wait(timeout: 5)
    end

    assert_equal 2, stored_count
    assert_equal 2, JSON.parse(File.read(File.join(@directory, "images", "manifest.json")))["images"].size
    assert File.file?(@settings["archive"]["path"])
    assert_includes File.read(@settings["logging"]["path"]), "Application completed successfully"
  end

  def test_engine_can_run_again_after_an_async_failure
    @image_request_hook = ->(_request) { raise "Source temporarily unavailable" }
    engine = WebDataCollector::Engine.new(@config_path)

    capture_io do
      task = engine.run_async
      assert_raises(Mechanize::ResponseCodeError) { task.value(timeout: 5) }
      assert_equal :failed, task.status
      assert_includes File.read(@settings["logging"]["path"]), "Application error"
      @image_request_hook = nil
      assert_equal 2, engine.run_async.value(timeout: 5).size
    end

    assert_equal 2, stored_count
  end

  def test_dsl_runs_in_background_and_keeps_filtering_and_exports
    entered = Queue.new
    release = Queue.new
    @image_request_hook = lambda do |request|
      if request.path == "/movies"
        entered << true
        release.pop
      end
    end
    runner = WebDataCollector::Dsl::Runner.new(build_pipeline)

    capture_io do
      task = runner.run_async
      Timeout.timeout(5) { entered.pop }
      assert task.running?
      rejected = runner.run_async
      assert_raises(ThreadError) { rejected.value(timeout: 5) }
      release << true
      assert_equal ["Frozen"], task.value(timeout: 5).map(&:title)
    ensure
      release << true
      task&.wait(timeout: 5)
    end

    assert_equal 1, stored_count
    assert_equal ["Frozen"], YAML.safe_load_file(File.join(@directory, "filtered.yaml")).map { |item| item["title"] }
    assert_includes File.read(@settings["logging"]["path"]), "DSL pipeline completed successfully"
  end

  def test_async_main_command_completes_before_process_exit
    output, error, status = Open3.capture3(RbConfig.ruby, "main.rb", "--async", @config_path)

    assert status.success?, error
    assert_includes output, "Async task started"
    assert_includes output, "Task status: completed"
    assert_equal 2, stored_count
    assert File.exist?(File.join(@directory, "output", "movies.yaml"))
    assert File.file?(@settings["archive"]["path"])
  end

  def test_invalid_dsl_configuration_is_reported_as_a_task_failure
    pipeline = WebDataCollector::Dsl::Pipeline.new("Invalid async pipeline")
    task = WebDataCollector::Dsl::Runner.new(pipeline).run_async

    assert_raises(ArgumentError) { task.value(timeout: 5) }
    assert_equal :failed, task.status
    assert_instance_of ArgumentError, task.error
  end

  def test_async_main_command_returns_failure_to_the_shell
    @settings["source"]["url"] = "#{@base_url}/missing"
    File.write(@config_path, YAML.dump(@settings))

    output, error, status = Open3.capture3(RbConfig.ruby, "main.rb", @config_path, "--async")

    refute status.success?
    assert_equal 1, status.exitstatus
    assert_includes output, "Task status: failed"
    assert_includes error, "Application failed"
  end

  def test_async_dsl_command_uses_the_existing_dsl_file_format
    pipeline_path = File.join(@directory, "pipeline.rb")
    File.write(pipeline_path, <<~RUBY)
      pipeline "Async CLI" do
        settings["logging"]["path"] = #{@settings["logging"]["path"].inspect}
        source #{"#{@base_url}/movies".inspect}
        extract "table.wikitable"
        field :title, selector: "th:nth-child(1)"
        field :url, selector: "th:nth-child(1) a", attribute: "href", type: :url
        filter { |movie| movie.title == "Frozen" }
        save_to :sqlite, path: #{@settings["database"]["path"].inspect}, table: "movies", unique_field: :url
        export :yaml, path: #{File.join(@directory, "filtered.yaml").inspect}
        archive path: #{File.join(@directory, "filtered.zip").inspect}
      end
    RUBY

    output, error, status = Open3.capture3(RbConfig.ruby, "additional/dsl_main.rb", pipeline_path, "--async")

    assert status.success?, error
    assert_includes output, "Task status: completed"
    assert_equal 1, stored_count
    assert File.file?(File.join(@directory, "filtered.zip"))
  end

  private

  def stored_count
    database = SQLite3::Database.new(@settings["database"]["path"])
    database.get_first_value("SELECT COUNT(*) FROM movies")
  ensure
    database&.close
  end

  def build_pipeline
    pipeline = WebDataCollector::Dsl::Pipeline.new("Async filtered movies")
    pipeline.source("#{@base_url}/movies")
    pipeline.extract("table.wikitable")
    pipeline.field(:title, selector: "th:nth-child(1)")
    pipeline.field(:url, selector: "th:nth-child(1) a", attribute: "href", type: :url)
    pipeline.filter { |movie| movie.title == "Frozen" }
    pipeline.save_to(:sqlite, path: @settings["database"]["path"], table: "movies", unique_field: :url)
    pipeline.export(:yaml, path: File.join(@directory, "filtered.yaml"))
    pipeline.settings["logging"]["path"] = @settings["logging"]["path"]
    pipeline
  end
end
