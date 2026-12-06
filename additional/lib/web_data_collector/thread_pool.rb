require "thread"

module WebDataCollector
  class ThreadPool
    def initialize(size:)
      unless size.is_a?(Integer) && size.positive?
        raise ArgumentError, "Thread pool size must be a positive integer"
      end
      @size = size
    end

    def map(items, setup: nil, cleanup: nil, &operation)
      raise ArgumentError, "Thread pool requires a block" unless operation

      values = items.each.to_a
      return [] if values.empty?

      jobs = Queue.new
      values.each_with_index { |item, index| jobs << [index, item] }
      jobs.close
      results = Array.new(values.size)
      result_mutex = Mutex.new
      errors = Queue.new
      threads = []

      begin
        [@size, values.size].min.times do |worker_index|
          threads << Thread.new do
            Thread.current.name = "web-data-worker-#{worker_index}"
            Thread.current.report_on_exception = false
            resource = nil
            ready = false
            begin
              resource = setup&.call(worker_index)
              ready = true
              while (job = jobs.pop)
                index, item = job
                value = operation.call(item, resource)
                result_mutex.synchronize { results[index] = value }
              end
            rescue StandardError => e
              errors << e
            ensure
              begin
                cleanup&.call(resource) if ready
              rescue StandardError => e
                errors << e
              end
            end
          end
        end
      ensure
        threads.each(&:join)
      end

      raise errors.pop unless errors.empty?

      results
    end
  end
end
