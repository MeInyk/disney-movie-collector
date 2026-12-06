require "thread"
require "timeout"

module WebDataCollector
  class AsyncTask
    def self.start(&operation)
      new(&operation)
    end

    def initialize(&operation)
      raise ArgumentError, "Async task requires a block" unless operation

      @mutex = Mutex.new
      @status = :pending
      @result = nil
      @error = nil
      @thread = Thread.new do
        Thread.current.name = "web-data-async-#{object_id}"
        Thread.current.report_on_exception = false
        begin
          @mutex.synchronize { @status = :running }
          result = operation.call
          @mutex.synchronize do
            @result = result
            @status = :completed
          end
        rescue Exception => e # Preserve task exceptions for the caller of value.
          @mutex.synchronize do
            @error = e
            @status = :failed
          end
        end
      end
    end

    def status
      @mutex.synchronize { @status }
    end

    def running?
      status == :running
    end

    def finished?
      [:completed, :failed].include?(status)
    end

    def error
      @mutex.synchronize { @error }
    end

    def wait(timeout: nil)
      if !timeout.nil? &&
         !((timeout.is_a?(Integer) || timeout.is_a?(Float)) && timeout.finite? && timeout >= 0)
        raise ArgumentError, "Async wait timeout must be a non-negative number"
      end
      raise ThreadError, "Async task cannot wait for itself" if Thread.current == @thread

      @thread.join(timeout) ? self : nil
    end

    def value(timeout: nil)
      unless wait(timeout: timeout)
        raise Timeout::Error, "Async task did not finish within the timeout"
      end
      result, error = @mutex.synchronize { [@result, @error] }
      raise error if error

      result
    end
  end
end
