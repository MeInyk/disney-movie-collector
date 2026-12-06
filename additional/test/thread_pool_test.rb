require "./test/test_helper"
require "timeout"

class ThreadPoolTest < Minitest::Test
  def test_worker_count_is_bounded_and_jobs_overlap
    started = Queue.new
    release = Queue.new
    runner = Thread.new do
      WebDataCollector::ThreadPool.new(size: 3).map((0...6).to_a) do |item|
        started << Thread.current.object_id
        release.pop
        item * 2
      end
    end

    active = Timeout.timeout(5) { Array.new(3) { started.pop } }
    assert_equal 3, active.uniq.size
    assert started.empty?
    6.times { release << true }
    assert_equal [0, 2, 4, 6, 8, 10], Timeout.timeout(5) { runner.value }
  ensure
    6.times { release << true } if release
    runner&.join(5)
  end

  def test_results_keep_input_order_when_jobs_finish_in_reverse_order
    started = Queue.new
    completed = Queue.new
    gates = Array.new(3) { Queue.new }
    runner = Thread.new do
      WebDataCollector::ThreadPool.new(size: 3).map([0, 1, 2]) do |item|
        started << item
        gates[item].pop
        completed << item
        item * 2
      end
    end

    assert_equal [0, 1, 2], Timeout.timeout(5) { Array.new(3) { started.pop } }.sort
    [2, 1, 0].each do |item|
      gates[item] << true
      assert_equal item, Timeout.timeout(5) { completed.pop }
    end
    assert_equal [0, 2, 4], Timeout.timeout(5) { runner.value }
  ensure
    gates&.each { |gate| gate << true }
    runner&.join(5)
  end

  def test_errors_are_propagated_after_all_workers_clean_up
    cleaned = Queue.new
    completed = Queue.new
    error = assert_raises(RuntimeError) do
      WebDataCollector::ThreadPool.new(size: 3).map(
        [:broken, :first, :second],
        setup: ->(_index) { Thread.current },
        cleanup: ->(owner) { cleaned << [owner, Thread.current] }
      ) do |item|
        raise "Worker failed" if item == :broken

        completed << item
      end
    end

    assert_equal "Worker failed", error.message
    assert_equal 2, completed.size
    assert_equal 3, cleaned.size
    3.times do
      owner, closer = cleaned.pop
      assert_same owner, closer
      refute owner.alive?
    end
  end

  def test_setup_and_cleanup_failures_do_not_leave_workers_running
    cleaned = Queue.new
    error = assert_raises(RuntimeError) do
      WebDataCollector::ThreadPool.new(size: 3).map(
        [1, 2, 3],
        setup: ->(index) { raise "Setup failed" if index.zero?; Thread.current },
        cleanup: ->(thread) { cleaned << thread }
      ) { |item| item }
    end
    assert_equal "Setup failed", error.message
    assert_equal 2, cleaned.size
    2.times { refute cleaned.pop.alive? }

    error = assert_raises(RuntimeError) do
      WebDataCollector::ThreadPool.new(size: 2).map(
        [1, 2], setup: ->(_index) { Thread.current },
        cleanup: ->(thread) { cleaned << thread; raise "Cleanup failed" }
      ) { |item| item }
    end
    assert_equal "Cleanup failed", error.message
    assert_equal 2, cleaned.size
    2.times { refute cleaned.pop.alive? }
  end

  def test_empty_input_and_invalid_pool_sizes
    [0, -1, 1.5, "2"].each do |size|
      assert_raises(ArgumentError) { WebDataCollector::ThreadPool.new(size: size) }
    end
    pool = WebDataCollector::ThreadPool.new(size: 4)
    assert_equal [], pool.map([], setup: ->(_index) { flunk "No worker should start" }) { |item| item }
    assert_raises(ArgumentError) { pool.map([1]) }
  end
end
