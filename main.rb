require "./lib/web_data_collector"

begin
  config_path = ARGV.find { |argument| argument != "--async" } || "config/settings.yml"

  engine = WebDataCollector::Engine.new(config_path)
  if ARGV.include?("--async")
    WebDataCollector::AsyncConsole.wait(engine.run_async)
  else
    engine.run
  end
rescue StandardError => e
  warn "Application failed: #{e.message}"
  exit 1
end
