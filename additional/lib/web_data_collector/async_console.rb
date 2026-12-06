module WebDataCollector
  class AsyncConsole
    def self.wait(task, output: $stdout)
      output.puts "Async task started"
      previous = nil
      loop do
        current = task.status
        output.puts "Task status: #{current}" unless current == previous
        previous = current
        break if task.wait(timeout: 0.1)
      end
      current = task.status
      output.puts "Task status: #{current}" unless current == previous
      task.value
    end
  end
end
