require "./test/test_helper"
require "stringio"

class AsyncConsoleTest < Minitest::Test
  def test_console_reports_completion_and_returns_the_value
    output = StringIO.new
    task = WebDataCollector::AsyncTask.start { :result }

    assert_equal :result, WebDataCollector::AsyncConsole.wait(task, output: output)
    assert_includes output.string, "Async task started"
    assert_includes output.string, "Task status: completed"
  end

  def test_console_reports_failure_and_propagates_the_error
    output = StringIO.new
    task = WebDataCollector::AsyncTask.start { raise ArgumentError, "Operation failed" }

    assert_raises(ArgumentError) { WebDataCollector::AsyncConsole.wait(task, output: output) }
    assert_includes output.string, "Task status: failed"
  end
end
