require "./test/test_helper"
require "timeout"

class AsyncTaskTest < Minitest::Test
  def test_start_returns_while_work_is_still_running
    entered = Queue.new
    release = Queue.new
    result = Object.new
    task = WebDataCollector::AsyncTask.start do
      entered << Thread.current
      release.pop
      result
    end
    worker = Timeout.timeout(5) { entered.pop }

    refute_same Thread.current, worker
    assert task.running?
    refute task.finished?
    assert_nil task.error
    assert_nil task.wait(timeout: 0)
    release << true

    assert_same task, task.wait(timeout: 5)
    assert_same result, task.value
    assert_same result, task.value
    assert_equal :completed, task.status
    assert task.finished?
    refute worker.alive?
  ensure
    release << true if release
    task&.wait(timeout: 5)
  end

  def test_failure_is_retained_and_reraised_when_value_is_requested
    original = ArgumentError.new("Invalid operation")
    task = WebDataCollector::AsyncTask.start { raise original }

    assert_same task, task.wait(timeout: 5)
    assert_equal :failed, task.status
    assert task.finished?
    assert_same original, task.error
    assert_same original, assert_raises(ArgumentError) { task.value }
    assert_same original, assert_raises(ArgumentError) { task.value }
  end

  def test_script_errors_also_produce_a_terminal_state
    task = WebDataCollector::AsyncTask.start { raise SyntaxError, "Invalid DSL syntax" }

    assert_same task, task.wait(timeout: 5)
    assert_equal :failed, task.status
    assert_raises(SyntaxError) { task.value }
  end

  def test_wait_timeout_does_not_cancel_the_task
    entered = Queue.new
    release = Queue.new
    task = WebDataCollector::AsyncTask.start do
      entered << true
      release.pop
      :finished_later
    end
    Timeout.timeout(5) { entered.pop }

    assert_nil task.wait(timeout: 0.01)
    assert_raises(Timeout::Error) { task.value(timeout: 0) }
    assert task.running?
    assert_nil task.error
    release << true
    assert_equal :finished_later, task.value(timeout: 5)
  ensure
    release << true if release
    task&.wait(timeout: 5)
  end

  def test_multiple_callers_can_wait_for_the_same_result
    release = Queue.new
    result = Object.new
    task = WebDataCollector::AsyncTask.start { release.pop; result }
    waiters = Array.new(4) { Thread.new { task.value(timeout: 5) } }
    release << true

    waiters.each { |thread| assert_same result, thread.value }
    assert_equal :completed, task.status
  ensure
    release << true if release
    task&.wait(timeout: 5)
    waiters&.each { |thread| thread.join(5) }
  end

  def test_a_task_cannot_wait_for_itself
    release = Queue.new
    task = WebDataCollector::AsyncTask.start do
      release.pop
      task.wait
    end
    release << true

    error = assert_raises(ThreadError) { task.value(timeout: 5) }
    assert_match(/itself/, error.message)
    assert_equal :failed, task.status
  ensure
    release << true if release
    task&.wait(timeout: 5)
  end

  def test_invalid_timeouts_and_missing_operation
    assert_raises(ArgumentError) { WebDataCollector::AsyncTask.start }
    release = Queue.new
    task = WebDataCollector::AsyncTask.start { release.pop }
    [-1, "1", Float::NAN, Float::INFINITY].each do |timeout|
      assert_raises(ArgumentError) { task.wait(timeout: timeout) }
    end
  ensure
    release << true if release
    task&.wait(timeout: 5)
  end
end
