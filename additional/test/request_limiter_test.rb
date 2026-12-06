require "./test/test_helper"

class RequestLimiterTest < Minitest::Test
  def test_interval_is_shared_by_all_threads
    now = 0.0
    waits = []
    limiter = WebDataCollector::RequestLimiter.new(
      0.25, clock: -> { now },
      sleeper: ->(seconds) { waits << seconds; Thread.pass; now += seconds }
    )

    threads = Array.new(4) { Thread.new { limiter.wait } }
    threads.each(&:join)

    assert_equal [0.25, 0.25, 0.25], waits
    assert_equal 0.75, now
  end

  def test_early_wakeup_does_not_shorten_the_interval
    now = 0.0
    calls = 0
    limiter = WebDataCollector::RequestLimiter.new(
      1, clock: -> { now },
      sleeper: ->(seconds) { calls += 1; now += calls == 1 ? 0.25 : seconds }
    )

    limiter.wait
    limiter.wait

    assert_equal 1.0, now
    assert_equal 2, calls
  end

  def test_zero_interval_and_invalid_values
    limiter = WebDataCollector::RequestLimiter.new(0, sleeper: ->(_seconds) { flunk "Unexpected wait" })
    3.times { limiter.wait }
    [-1, "1", nil, Float::NAN].each do |interval|
      assert_raises(ArgumentError) { WebDataCollector::RequestLimiter.new(interval) }
    end
  end
end
