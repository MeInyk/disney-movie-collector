require "./lib/web_data_collector"

worker = nil
begin
  stop_requested = false
  %w[INT TERM].each do |signal|
    Signal.trap(signal) { stop_requested = true }
  rescue ArgumentError
  end

  worker = WebDataCollector::BackgroundQueue.start_worker
  puts "Mail worker ready; queue: #{WebDataCollector::BackgroundQueue.queue_name}; stop with Ctrl+C"
  sleep 0.25 until stop_requested
rescue StandardError => e
  warn "Mail worker failed: #{e.message}"
  exit 1
ensure
  worker&.stop
end
