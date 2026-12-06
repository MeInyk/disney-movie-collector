require "./test/test_helper"
require "webrick"
require "yaml"
require "json"
require "digest"
require "fileutils"
require "open3"
require "rbconfig"

class ParserDiagnosticsIntegrationTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: 0,
                                     Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
    @url = "http://127.0.0.1:#{@server.listeners.first.addr[1]}/movies"
    @html = <<~HTML
      <table class="wikitable">
        <tr><th>Title</th><th>Rating</th></tr>
        <tr><th><a href="/one">One</a></th><td>2</td></tr>
        <tr><th><a href="/two">Two</a></th><td>bad</td></tr>
        <tr><th>No URL</th><td>3</td></tr>
      </table>
    HTML
    @server.mount_proc("/movies") do |_request, response|
      response["Content-Type"] = "text/html; charset=utf-8"
      response.body = @html
    end
    @thread = Thread.new { @server.start }
    @settings = YAML.safe_load_file("config/settings.yml")
    @settings["application"]["log_level"] = "debug"
    @settings["source"]["url"] = @url
    @settings["source"]["fields"] = {
      "title" => { "selector" => "th:nth-child(1)", "type" => "string" },
      "url" => { "selector" => "th:nth-child(1) a", "attribute" => "href", "type" => "url" },
      "rating" => { "selector" => "td:nth-child(2)", "type" => "integer" }
    }
    @settings["database"]["path"] = File.join(@directory, "movies.sqlite3")
    @settings["output"]["directory"] = File.join(@directory, "output")
    @settings["logging"]["path"] = File.join(@directory, "application.log")
    @settings["images"]["enabled"] = false
    @settings["archive"]["path"] = File.join(@directory, "movies.zip")
    @config_path = File.join(@directory, "settings.yml")
    File.write(@config_path, YAML.dump(@settings))
  end

  def teardown
    @server&.shutdown
    @thread&.join(2)
    FileUtils.remove_entry(@directory)
  end

  def test_engine_reports_partial_data_and_exports_only_valid_rows
    stdout, = capture_io { WebDataCollector::Engine.new(@config_path).run }
    assert_includes stdout, "Parser skipped rows: 1"
    assert_includes stdout, "Parser field warnings: 2"
    records = JSON.parse(File.read(File.join(@settings["output"]["directory"], "movies.json")))
    assert_equal %w[One Two], records.map { |record| record["title"] }
    assert_equal [2, nil], records.map { |record| record["rating"] }
    assert_includes File.read(@settings["logging"]["path"]), "Row 3, field rating: invalid integer value"
  end

  def test_dsl_reports_the_same_partial_data_diagnostics
    definition = pipeline
    stdout, = capture_io { WebDataCollector::Dsl::Runner.new(definition).run }
    assert_includes stdout, "Parser skipped rows: 1"
    assert_includes stdout, "Parser field warnings: 2"
    records = JSON.parse(File.read(File.join(@settings["output"]["directory"], "movies.json")))
    assert_equal %w[One Two], records.map { |record| record["title"] }
  end

  def test_structure_errors_preserve_previous_database_exports_and_archive_in_both_runners
    engine = WebDataCollector::Engine.new(@config_path)
    capture_io { engine.run }
    paths = [@settings["database"]["path"], @settings["archive"]["path"]] +
            Dir.glob(File.join(@settings["output"]["directory"], "*"))
    original = paths.to_h { |path| [path, Digest::SHA256.file(path).hexdigest] }
    @html = "<html><p>The table was removed</p></html>"
    task = engine.run_async
    assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { task.value(timeout: 5) }
    assert_equal :failed, task.status
    assert_raises(WebDataCollector::SimpleWebsiteParser::StructureError) { WebDataCollector::Dsl::Runner.new(pipeline).run }
    assert_equal original, paths.to_h { |path| [path, Digest::SHA256.file(path).hexdigest] }
    assert_includes File.read(@settings["logging"]["path"]), "Required table not found"
  end

  def test_main_command_reports_a_structure_error_and_returns_failure_to_the_shell
    @html = "<p>No table</p>"
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, "main.rb", "--async", @config_path)
    assert_equal 1, status.exitstatus
    assert_includes stdout, "Task status: failed"
    assert_includes stderr, "Required table not found"
    assert_includes stderr, "source.table_selector"
    refute File.exist?(@settings["database"]["path"])
  end

  def test_dsl_command_reports_absent_data_without_creating_results
    @html = '<table class="wikitable"><tr><th>Only a header</th></tr></table>'
    path = File.join(@directory, "pipeline.rb")
    File.write(path, <<~RUBY)
      pipeline "Changed page CLI" do
        settings["logging"]["path"] = #{@settings["logging"]["path"].inspect}
        source #{@url.inspect}
        extract "table.wikitable"
        field :title, selector: "th:nth-child(1)"
        field :url, selector: "th:nth-child(1) a", attribute: "href", type: :url
        save_to :sqlite, path: #{@settings["database"]["path"].inspect}, table: "movies", unique_field: :url
        export :json, path: #{File.join(@settings["output"]["directory"], "movies.json").inspect}
      end
    RUBY
    _stdout, stderr, status = Open3.capture3(RbConfig.ruby, "additional/dsl_main.rb", path)
    assert_equal 1, status.exitstatus
    assert_includes stderr, "No valid records were found"
    refute File.exist?(@settings["database"]["path"])
    refute Dir.exist?(@settings["output"]["directory"])
  end

  private

  def pipeline
    definition = WebDataCollector::Dsl::Pipeline.new("Parser diagnostics")
    definition.settings.replace(Marshal.load(Marshal.dump(@settings)))
    @settings["output"]["formats"].each do |format|
      definition.exports << { format: format, path: File.join(@settings["output"]["directory"], "movies.#{format}") }
    end
    definition
  end
end
