require "./test/test_helper"
require "minitest/mock"
require "./additional/test/support/mail_delivery_helper"
require "logger"
require "stringio"

class ArchiveDeliveryTest < Minitest::Test
  include MailDeliveryHelper

  def setup
    prepare_mail_delivery
    @log = StringIO.new
  end

  def teardown
    remove_mail_delivery
  end

  def delivery
    WebDataCollector::ArchiveDelivery.new(@config, Logger.new(@log))
  end

  def test_enqueue_keeps_an_independent_binary_snapshot_and_string_only_job_data
    original = File.binread(@archive_path)
    stored = nil
    push = lambda do |store|
      stored = store
      store.metadata.fetch("id")
    end
    id = WebDataCollector::BackgroundQueue.stub(:push, push) { delivery.enqueue(@archive_path) }
    File.binwrite(@archive_path, "a subsequent run replaced the original ZIP")

    assert_match(/\A[0-9a-f]{24}\z/, id)
    assert_equal original, File.binread(stored.archive_path)
    assert_equal Digest::SHA256.hexdigest(original), stored.metadata["sha256"]
    assert_equal "мультфільми.zip", stored.metadata["filename"]
    assert_equal "queued", stored.status["state"]
    assert_equal 0, stored.status["attempts"]
    assert_equal stored.metadata, JSON.parse(JSON.generate(stored.metadata))
    assert_includes @log.string, "Archive mail queued: #{id}"
  end

  def test_queue_failure_retains_the_archive_and_records_the_error
    push = ->(_store) { raise IOError, "Redis is unavailable" }
    WebDataCollector::BackgroundQueue.stub(:push, push) do
      assert_raises(IOError) { delivery.enqueue(@archive_path) }
    end
    store = WebDataCollector::DeliveryStore.new(Dir.glob(File.join(@settings["delivery"]["spool_directory"], "*")).fetch(0))
    assert_equal File.binread(@archive_path), File.binread(store.archive_path)
    assert_equal "queue_failed", store.status["state"]
    assert_equal "IOError", store.status["error"]
    assert_includes @log.string, "Archive mail queue error"
  end

  def test_disabled_delivery_does_not_create_files_or_access_redis
    @config[:delivery] = { "enabled" => false }
    WebDataCollector::BackgroundQueue.stub(:push, ->(*) { flunk "Redis must not be accessed" }) do
      assert_nil delivery.enqueue(nil)
    end
    refute Dir.exist?(@settings["delivery"]["spool_directory"])
  end

  def test_missing_or_non_zip_attachment_is_rejected
    assert_raises(ArgumentError) { delivery.enqueue("missing.zip") }
    invalid = File.join(@directory, "movies.json")
    File.write(invalid, "{}")
    assert_raises(ArgumentError) { delivery.enqueue(invalid) }
  end

  def test_separate_runs_have_separate_snapshots
    WebDataCollector::BackgroundQueue.stub(:push, ->(store) { store.metadata["id"] }) do
      first = delivery.enqueue(@archive_path)
      second = delivery.enqueue(@archive_path)
      refute_equal first, second
      root = @settings["delivery"]["spool_directory"]
      assert File.file?(File.join(root, first, "archive.zip"))
      assert File.file?(File.join(root, second, "archive.zip"))
    end
  end
end
