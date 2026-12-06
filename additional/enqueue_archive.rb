require "./lib/web_data_collector"

begin
  path = ARGV.fetch(0) { raise ArgumentError, "Usage: bundle exec ruby additional/enqueue_archive.rb ARCHIVE [CONFIG]" }
  config = WebDataCollector::Configurator.new(ARGV[1] || "additional/config/settings_mailpit.yml")
  id = WebDataCollector::ArchiveDelivery.new(config).enqueue(path)
  raise ArgumentError, "Mail delivery is disabled in this configuration" unless id

  puts "Mail job queued: #{id}"
  puts "Status: #{config[:delivery]['spool_directory']}/#{id}/status.json"
rescue StandardError => e
  warn "Mail queue failed: #{e.message}"
  exit 1
end
