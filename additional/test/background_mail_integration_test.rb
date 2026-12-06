require "./test/test_helper"
require "minitest/mock"
require "./additional/test/support/mail_delivery_helper"
require "net/http"
require "mail"
require "open3"
require "rbconfig"
require "timeout"
require "socket"
require "sidekiq"

class BackgroundMailIntegrationTest < Minitest::Test
  include MailDeliveryHelper

  def setup
    unless ENV["BACKGROUND_TEST_REDIS_URL"] && ENV["BACKGROUND_TEST_MAILPIT_URL"]
      skip "Run bundle exec rake test_all to include Redis and Mailpit integration"
    end
    prepare_mail_delivery
    @message_ids = []
    @old_redis = ENV["REDIS_URL"]
    @old_queue = ENV["MAIL_QUEUE"]
    ENV["REDIS_URL"] = ENV.fetch("BACKGROUND_TEST_REDIS_URL")
    @queue = "archive_mail_test_#{SecureRandom.hex(8)}"
    ENV["MAIL_QUEUE"] = @queue
    @pool = Sidekiq::RedisConnection.create(WebDataCollector::BackgroundQueue.redis_options.merge(size: 1))
    @subject = "Перевірка архіву #{SecureRandom.hex(8)}"
    @settings["delivery"]["subject"] = @subject
    @settings["delivery"]["smtp"]["port"] = Integer(ENV.fetch("BACKGROUND_TEST_SMTP_PORT", "1025"))
    @collection = WebDataCollector::ItemCollection.new
    @collection.add(WebDataCollector::Item.new(%w[title url], title: "Мавка: Лісова пісня", url: "https://example.test/mavka"))
  end

  def teardown
    stop_worker
    if @pool
      @pool.with do |redis|
        redis.call("ZRANGE", "retry", "0", "-1").each do |entry|
          redis.call("ZREM", "retry", entry) if JSON.parse(entry)["queue"] == @queue
        end
        redis.call("DEL", "queue:#{@queue}")
        redis.call("SREM", "queues", @queue)
      end
      @pool.shutdown { |connection| connection.close }
    end
    @message_ids&.each { |id| mailpit_request("/api/v1/messages", method: :delete, body: { "IDs" => [id] }) }
  ensure
    if @directory
      ENV["REDIS_URL"] = @old_redis
      ENV["MAIL_QUEUE"] = @old_queue
    end
    remove_mail_delivery
  end

  def test_engine_and_dsl_deliver_snapshots_through_a_real_worker_and_retry_smtp_errors
    settings = Marshal.load(Marshal.dump(@settings))
    settings["database"]["path"] = File.join(@directory, "engine.sqlite3")
    settings["output"]["directory"] = File.join(@directory, "engine")
    settings["archive"]["path"] = File.join(@directory, "engine", "movies.zip")
    settings["logging"]["path"] = File.join(@directory, "engine.log")
    config_path = File.join(@directory, "settings.yml")
    File.write(config_path, YAML.dump(settings))
    stdout, = capture_io { WebDataCollector::Engine.new(config_path).run_async(collection: @collection).value(timeout: 10) }
    assert_includes stdout, "Mail job queued:"
    assert_includes File.read(settings["logging"]["path"]), "Archive mail queued:"

    pipeline = mail_pipeline
    parser = Object.new
    collection = @collection
    parser.define_singleton_method(:parse) { collection }
    WebDataCollector::SimpleWebsiteParser.stub(:new, parser) do
      capture_io { WebDataCollector::Dsl::Runner.new(pipeline).run }
    end

    queued = @pool.with { |redis| redis.call("LRANGE", "queue:#{@queue}", "0", "-1") }.map { |entry| JSON.parse(entry) }
    assert_equal 2, queued.size
    assert queued.all? { |entry| entry["class"] == "WebDataCollector::ArchiveMailJob" && entry["args"].size == 1 && entry["args"][0].is_a?(String) }
    stores = queued.map { |entry| WebDataCollector::DeliveryStore.new(entry["args"].fetch(0)) }
    snapshot_hashes = stores.map { |store| Digest::SHA256.file(store.archive_path).hexdigest }
    File.binwrite(settings["archive"]["path"], "Replaced by a later run")

    start_worker
    wait_until { stores.all? { |store| store.status["state"] == "sent" } }
    messages = wait_until do
      found = JSON.parse(mailpit_request("/api/v1/messages?limit=1000").body).fetch("messages").select do |entry|
        [@subject, "#{@subject} DSL"].include?(entry["Subject"])
      end
      found if found.size == 2
    end
    @message_ids.concat(messages.map { |entry| entry.fetch("ID") })
    received_hashes = messages.map do |message|
      mail = Mail.read_from_string(mailpit_request("/api/v1/message/#{message.fetch('ID')}/raw").body)
      assert_equal [@settings["delivery"]["to"]], mail.to
      assert_equal 1, mail.attachments.size
      attachment = mail.attachments.first
      assert_equal "movies.zip", attachment.filename
      Digest::SHA256.hexdigest(attachment.decoded)
    end
    assert_equal snapshot_hashes.sort, received_hashes.sort
    stores.each { |store| assert_equal 1, store.status["attempts"] }

    failed_settings = Marshal.load(Marshal.dump(@settings))
    port_probe = TCPServer.new("127.0.0.1", 0)
    failed_settings["delivery"]["smtp"]["port"] = port_probe.addr[1]
    port_probe.close
    failed_id = WebDataCollector::ArchiveDelivery.new(failed_settings.transform_keys(&:to_sym)).enqueue(@archive_path)
    failed = WebDataCollector::DeliveryStore.new(File.join(@settings["delivery"]["spool_directory"], failed_id))
    wait_until { failed.status["state"] == "failed" }
    retry_payload = wait_until do
      entries = @pool.with { |redis| redis.call("ZRANGE", "retry", "0", "-1") }
      entries.map { |entry| JSON.parse(entry) }.find { |entry| entry["jid"] == failed_id }
    end
    assert_equal 0, retry_payload["retry_count"]
    assert_equal 3, retry_payload["retry"]
    assert File.file?(failed.archive_path)
    assert_equal 1, failed.status["attempts"]
  end

  private

  def mail_pipeline
    pipeline = WebDataCollector::Dsl::Pipeline.new("Mail integration DSL")
    pipeline.source("https://example.test/movies")
    pipeline.extract("table", rows: "tr")
    pipeline.field(:title, selector: "th")
    pipeline.field(:url, selector: "a", attribute: "href", type: :url)
    pipeline.save_to(:sqlite, path: File.join(@directory, "dsl.sqlite3"), table: "movies", unique_field: :url)
    pipeline.export(:json, path: File.join(@directory, "dsl", "movies.json"))
    pipeline.archive(path: File.join(@directory, "dsl", "movies.zip"))
    pipeline.settings["logging"]["path"] = File.join(@directory, "dsl.log")
    delivery = @settings["delivery"]
    pipeline.email_archive(to: delivery["to"], from: delivery["from"], subject: "#{@subject} DSL",
                           smtp: delivery["smtp"], spool_directory: delivery["spool_directory"])
    pipeline
  end

  def start_worker
    script = <<~RUBY
      require "./lib/web_data_collector"
      $stdout.sync = true
      worker = nil
      begin
        worker = WebDataCollector::BackgroundQueue.start_worker
        puts "TEST_WORKER_READY"
        STDIN.gets
      ensure
        worker&.stop
      end
    RUBY
    @worker_input, output, @worker_wait = Open3.popen2e(
      { "REDIS_URL" => ENV.fetch("REDIS_URL"), "MAIL_QUEUE" => @queue }, RbConfig.ruby, "-e", script
    )
    @worker_output = +""
    ready = Queue.new
    @worker_reader = Thread.new do
      output.each_line do |line|
        @worker_output << line
        ready << true if line.include?("TEST_WORKER_READY")
      end
    ensure
      output.close
    end
    Timeout.timeout(15) { ready.pop }
  rescue Timeout::Error
    flunk "Worker did not start: #{@worker_output}"
  end

  def stop_worker
    return unless @worker_wait

    @worker_input.puts("stop") unless @worker_input.closed?
    @worker_input.close
    unless @worker_wait.join(20)
      Process.kill("KILL", @worker_wait.pid)
      @worker_wait.join
      flunk "Worker did not stop gracefully: #{@worker_output}"
    end
    @worker_reader&.join(5)
    assert @worker_wait.value.success?, @worker_output
  end

  def wait_until(timeout: 15)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      value = yield
      return value if value
      flunk "Timed out waiting for mail processing: #{@worker_output}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.05
    end
  end

  def mailpit_request(path, method: :get, body: nil)
    uri = URI("#{ENV.fetch('BACKGROUND_TEST_MAILPIT_URL')}#{path}")
    http = Net::HTTP.new(uri.host, uri.port, nil)
    http.open_timeout = 3
    http.read_timeout = 5
    request = method == :delete ? Net::HTTP::Delete.new(uri) : Net::HTTP::Get.new(uri)
    if body
      request["Content-Type"] = "application/json"
      request.body = JSON.generate(body)
    end
    response = http.request(request)
    raise "Mailpit returned HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)
    response
  end
end
