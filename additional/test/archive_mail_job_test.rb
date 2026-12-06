require "./test/test_helper"
require "minitest/mock"
require "./additional/test/support/mail_delivery_helper"
require "pony"
require "timeout"

class ArchiveMailJobTest < Minitest::Test
  include MailDeliveryHelper

  def setup
    prepare_mail_delivery
  end

  def teardown
    remove_mail_delivery
  end

  def test_successful_delivery_has_binary_attachment_unicode_headers_and_is_not_repeated
    store = create_delivery_store
    calls = []
    Pony.stub(:mail, ->(options) { calls << options }) do
      WebDataCollector::ArchiveMailJob.new.perform(store.directory)
      WebDataCollector::ArchiveMailJob.new.perform(store.directory)
    end
    assert_equal 1, calls.size
    options = calls.fetch(0)
    assert_equal File.binread(@archive_path), options[:attachments]["мультфільми.zip"]
    assert_equal @settings["delivery"]["subject"], options[:subject]
    assert_equal :smtp, options[:via]
    assert_equal "UTF-8", options[:charset]
    assert_equal false, options[:via_options][:enable_starttls_auto]
    assert_equal "sent", store.status["state"]
    assert_equal 1, store.status["attempts"]
    assert_nil store.status["error"]
  end

  def test_smtp_error_is_retained_and_raised_for_sidekiq_retry
    store = create_delivery_store
    Pony.stub(:mail, ->(*) { raise IOError, "SMTP unavailable" }) do
      assert_raises(IOError) { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
    end
    assert_equal "failed", store.status["state"]
    assert_equal "IOError", store.status["error"]
    assert File.file?(store.archive_path)
    Pony.stub(:mail, ->(*) {}) { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
    assert_equal "sent", store.status["state"]
    assert_equal 2, store.status["attempts"]
    assert_equal 3, WebDataCollector::ArchiveMailJob.get_sidekiq_options["retry"]
  end

  def test_checksum_failure_prevents_sending_a_changed_snapshot
    store = create_delivery_store
    File.binwrite(store.archive_path, "corrupt ZIP")
    Pony.stub(:mail, ->(*) { flunk "Changed attachment must not be sent" }) do
      assert_raises(IOError) { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
    end
    assert_equal "failed", store.status["state"]
  end

  def test_missing_snapshot_is_recorded_without_sending
    store = create_delivery_store
    File.unlink(store.archive_path)
    Pony.stub(:mail, ->(*) { flunk "Missing attachment must not be sent" }) do
      assert_raises(Errno::ENOENT) { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
    end
    assert_equal "failed", store.status["state"]
  end

  def test_concurrent_duplicate_jobs_send_only_once
    store = create_delivery_store
    entered = Queue.new
    release = Queue.new
    threads = []
    calls = 0
    send_mail = lambda do |_options|
      calls += 1
      entered << true
      release.pop
    end
    Pony.stub(:mail, send_mail) do
      threads << Thread.new { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
      Timeout.timeout(5) { entered.pop }
      threads << Thread.new { WebDataCollector::ArchiveMailJob.new.perform(store.directory) }
      release << true
      threads.each(&:value)
    ensure
      release << true
      threads.each { |thread| thread.join(5) }
    end
    assert_equal 1, calls
    assert_equal "sent", store.status["state"]
  end

  def test_credentials_are_resolved_in_worker_and_starttls_is_required
    old_user = ENV["COLLECTOR_TEST_SMTP_USER"]
    old_password = ENV["COLLECTOR_TEST_SMTP_PASSWORD"]
    ENV["COLLECTOR_TEST_SMTP_USER"] = "local-user"
    ENV["COLLECTOR_TEST_SMTP_PASSWORD"] = "local-secret"
    smtp = @settings["delivery"]["smtp"]
    smtp.merge!("authentication" => "login", "tls" => "starttls",
                "username_env" => "COLLECTOR_TEST_SMTP_USER", "password_env" => "COLLECTOR_TEST_SMTP_PASSWORD")
    store = create_delivery_store
    refute_includes File.read(File.join(store.directory, "delivery.json")), "local-secret"
    captured = nil
    Pony.stub(:mail, ->(options) { captured = options }) do
      WebDataCollector::ArchiveMailJob.new.perform(store.directory)
    end
    assert_equal "local-user", captured[:via_options][:user_name]
    assert_equal "local-secret", captured[:via_options][:password]
    assert_equal :always, captured[:via_options][:enable_starttls]
    assert_equal false, captured[:via_options][:ssl]
    assert_equal "peer", captured[:via_options][:openssl_verify_mode]
  ensure
    ENV["COLLECTOR_TEST_SMTP_USER"] = old_user
    ENV["COLLECTOR_TEST_SMTP_PASSWORD"] = old_password
  end
end
