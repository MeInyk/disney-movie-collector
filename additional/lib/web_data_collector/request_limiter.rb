require "thread"

module WebDataCollector
  class RequestLimiter
    def initialize(interval, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) },
                   sleeper: ->(seconds) { Kernel.sleep(seconds) })
      unless (interval.is_a?(Integer) || interval.is_a?(Float)) &&
             interval.finite? && interval >= 0
        raise ArgumentError, "Request interval must be a non-negative number"
      end
      @interval = interval
      @clock = clock
      @sleeper = sleeper
      @mutex = Mutex.new
      @next_request_at = nil
    end

    def wait
      return if @interval.zero?

      @mutex.synchronize do
        if @next_request_at
          loop do
            remaining = @next_request_at - @clock.call
            break unless remaining.positive?

            @sleeper.call(remaining)
          end
        end
        @next_request_at = @clock.call + @interval
      end
    end
  end
end
