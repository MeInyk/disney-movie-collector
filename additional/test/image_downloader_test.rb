require "./test/test_helper"
require "./additional/test/support/image_test_server"
require "fileutils"
require "logger"
require "stringio"
require "json"
require "minitest/mock"
require "timeout"

class ImageDownloaderTest < Minitest::Test
  include ImageTestServer

  def setup
    start_image_server
    @directory = Dir.mktmpdir
    @image_directory = File.join(@directory, "images")
    @log = StringIO.new
    @config = {
      source: {
        "url" => "#{@base_url}/movies", "user_agent" => "ImageDownloaderTest/1.0",
        "fields" => { "title" => {}, "url" => {}, "image_url" => {} }
      },
      images: {
        "enabled" => true, "directory" => @image_directory,
        "selector" => ".infobox-image img", "page_field" => "url",
        "timeout" => 1, "delay" => 0
      }
    }
  end

  def teardown
    stop_image_server
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_downloads_binary_images_and_records_their_relationship_to_movies
    collection = items("/details/frozen", "/details/frozen_ii")

    result = downloader.download(collection)
    manifest = JSON.parse(File.read(result[:manifest]))

    assert_equal 2, result[:downloaded]
    assert_equal collection.map(&:url), manifest["images"].map { |entry| entry["record_url"] }
    paths = manifest["images"].map { |entry| entry["path"] }
    assert_equal 2, paths.uniq.size
    paths.each do |path|
      assert_equal IMAGE_BYTES, File.binread(path)
      assert_match(/\A[0-9a-f]{64}\.png\z/, File.basename(path))
    end
    assert_empty Dir.glob(File.join(@image_directory, "*.tmp"))
  end

  def test_repeated_runs_reuse_existing_images
    collection = items("/details/frozen")
    worker = downloader

    first = worker.download(collection)
    second = worker.download(collection)

    assert_equal 1, first[:downloaded]
    assert_equal 0, second[:downloaded]
    assert_equal 1, second[:cached]
    assert_equal 1, @requests["/assets/one/poster.png"]
    assert_equal "cached", JSON.parse(File.read(second[:manifest]))["images"].first["status"]
  end

  def test_direct_image_url_field_skips_article_requests
    direct_mode
    collection = items("/details/frozen")
    collection.first.image_url = "/assets/one/poster.png?download=poster.png"

    result = downloader.download(collection)

    assert_equal 1, result[:downloaded]
    assert_equal 0, @requests["/details/frozen"]
    assert_equal 1, @requests["/assets/one/poster.png"]
  end

  def test_missing_http_errors_non_image_and_empty_responses_do_not_stop_other_records
    direct_mode
    values = [nil, "/missing.png", "/not-an-image", "/empty.png", "/assets/one/poster.png"]
    collection = items(*values.each_index.map { |index| "/record/#{index}" })
    collection.each_with_index { |item, index| item.image_url = values[index] }

    result = downloader.download(collection)

    assert_equal 1, result[:downloaded]
    assert_equal 1, result[:missing]
    assert_equal 3, result[:failed]
    assert_includes @log.string, "Image download failed"
    assert_equal 5, JSON.parse(File.read(result[:manifest]))["images"].size
  end

  def test_missing_image_selector_is_reported
    result = downloader.download(items("/no-image"))

    assert_equal 1, result[:missing]
    assert_equal 0, result[:failed]
    assert_includes @log.string, "Image not found"
  end

  def test_non_http_urls_are_rejected
    direct_mode
    collection = items("/record/unsafe")
    collection.first.image_url = "file:///not-an-http-image.png"

    result = downloader.download(collection)

    assert_equal 1, result[:failed]
    assert_equal 0, result[:downloaded]
    assert_match(/HTTP/, JSON.parse(File.read(result[:manifest]))["images"].first["error"])
  end

  def test_protocol_relative_url_and_custom_attribute
    @config[:images].merge!("selector" => ".poster", "attribute" => "data-src")

    result = downloader.download(items("/details/custom"))

    assert_equal 1, result[:downloaded]
    entry = JSON.parse(File.read(result[:manifest]))["images"].first
    assert_equal "#{@base_url}/assets/one/poster.png", entry["image_url"]
  end

  def test_relative_image_url_uses_the_final_page_after_redirect
    @config[:images]["selector"] = ".poster"

    result = downloader.download(items("/redirect-details"))

    assert_equal 1, result[:downloaded]
    assert_equal 1, @requests["/catalog/poster.png"]
    assert_equal 0, @requests["/poster.png"]
  end

  def test_network_timeout_is_reported_and_processing_continues
    direct_mode
    @config[:images]["timeout"] = 0.05
    collection = items("/slow-record", "/good-record")
    collection.first.image_url = "/slow.png"
    collection.find { |item| item.url.end_with?("good-record") }.image_url = "/assets/one/poster.png"

    result = downloader.download(collection)

    assert_equal 1, result[:failed]
    assert_equal 1, result[:downloaded]
  end

  def test_disabled_downloader_makes_no_requests_or_directories
    @config[:images]["enabled"] = false

    result = downloader.download(items("/details/frozen"))

    assert_nil result[:manifest]
    assert_empty @requests
    refute Dir.exist?(@image_directory)
  end

  def test_parallel_downloads_overlap_within_the_worker_limit
    direct_mode
    @config[:images]["workers"] = 2
    started = Queue.new
    release = Queue.new
    @image_request_hook = lambda do |request|
      if request.path.start_with?("/parallel/")
        started << request.path
        release.pop
      end
    end
    collection = items("/one", "/two", "/three", "/four")
    collection.each { |item| item.image_url = "/parallel/#{item.url.split('/').last}.png" }
    runner = Thread.new { downloader.download(collection) }

    active = Timeout.timeout(5) { Array.new(2) { started.pop } }
    assert_equal 2, active.uniq.size
    4.times { release << true }
    result = Timeout.timeout(5) { runner.value }

    assert_equal 4, result[:downloaded]
    assert_equal 2, result[:workers]
    assert_equal 2, image_request_stats[:max_active]
    manifest = JSON.parse(File.read(result[:manifest]))
    assert_equal collection.map(&:url), manifest["images"].map { |entry| entry["record_url"] }
  ensure
    4.times { release << true } if release
    runner&.join(5)
  end

  def test_threads_download_a_shared_image_only_once
    direct_mode
    @config[:images]["workers"] = 4
    collection = items(*(0...12).map { |index| "/record/#{index}" })
    collection.each { |item| item.image_url = "/shared.png" }

    result = downloader.download(collection)

    assert_equal 1, result[:downloaded]
    assert_equal 11, result[:cached]
    assert_equal 0, result[:failed]
    assert_equal 1, image_request_stats[:counts]["/shared.png"]
    manifest = JSON.parse(File.read(result[:manifest]))
    paths = manifest["images"].map { |entry| entry["path"] }
    assert_equal 1, paths.uniq.size
    assert_equal IMAGE_BYTES, File.binread(paths.first)
    assert_empty Dir.glob(File.join(@image_directory, "*.tmp"))
  end

  def test_parallel_errors_are_counted_without_losing_successful_records
    direct_mode
    @config[:images]["workers"] = 3
    values = ["/missing.png", "/not-an-image", "/assets/one/poster.png", "/assets/two/poster.png"]
    collection = items(*values.each_index.map { |index| "/record/#{index}" })
    collection.each_with_index { |item, index| item.image_url = values[index] }

    result = downloader.download(collection)

    assert_equal 2, result[:failed]
    assert_equal 2, result[:downloaded]
    assert_equal 3, result[:workers]
    manifest = JSON.parse(File.read(result[:manifest]))
    assert_equal ["failed", "failed", "downloaded", "downloaded"], manifest["images"].map { |entry| entry["status"] }
  end

  def test_http_clients_are_owned_and_closed_by_their_worker_threads
    direct_mode
    @config[:images]["workers"] = 3
    collection = items("/broken", "/one", "/two")
    collection.each { |item| item.image_url = "#{item.url}.png" }
    agents = Queue.new
    factory = lambda do |name|
      agent = RecordingAgent.new(name)
      agents << agent
      agent
    end

    result = Mechanize.stub(:new, factory) { downloader.download(collection) }

    assert_equal 1, result[:failed]
    assert_equal 2, result[:downloaded]
    assert_equal 3, agents.size
    clients = Array.new(3) { agents.pop }
    assert_equal 3, clients.map(&:name).uniq.size
    clients.each do |client|
      assert_same client.owner, client.closed_by
      client.used_by.each { |thread| assert_same client.owner, thread }
      refute client.owner.alive?
    end
  end

  def test_empty_collection_starts_no_workers
    @config[:images]["workers"] = 4

    result = downloader.download(items)

    assert_equal 0, result[:workers]
    assert_empty @requests
    assert_empty JSON.parse(File.read(result[:manifest]))["images"]
  end

  def test_all_workers_share_one_request_limiter_including_redirects
    @config[:images].merge!("workers" => 2, "selector" => ".poster")
    admissions = Queue.new
    instances = Queue.new
    limiter = Object.new
    limiter.define_singleton_method(:wait) { admissions << Thread.current }
    factory = lambda do |_interval|
      instances << limiter
      limiter
    end

    result = WebDataCollector::RequestLimiter.stub(:new, factory) do
      downloader.download(items("/redirect-details", "/redirect-details?again=1"))
    end

    assert_equal 1, instances.size
    assert_equal 1, result[:downloaded]
    assert_equal 1, result[:cached]
    assert_equal 5, image_request_stats[:counts].values.sum
    assert_equal image_request_stats[:counts].values.sum, admissions.size
  end

  private

  def downloader
    WebDataCollector::ImageDownloader.new(@config, Logger.new(@log))
  end

  def direct_mode
    @config[:images].delete("selector")
    @config[:images]["url_field"] = "image_url"
  end

  def items(*paths)
    collection = WebDataCollector::ItemCollection.new
    paths.each_with_index do |path, index|
      collection.add(
        WebDataCollector::Item.new(
          %w[title url image_url], title: "Movie #{index}", url: "#{@base_url}#{path}"
        )
      )
    end
    collection
  end

  class RecordingAgent
    attr_accessor :user_agent, :open_timeout, :read_timeout
    attr_reader :name, :owner, :closed_by, :used_by, :pre_connect_hooks

    def initialize(name)
      @name = name
      @owner = Thread.current
      @used_by = []
      @pre_connect_hooks = []
    end

    def get(uri)
      @used_by << Thread.current
      @pre_connect_hooks.each { |hook| hook.call(self, nil) }
      raise "Connection failed" if uri.path == "/broken.png"

      Mechanize::File.new(uri, { "content-type" => "image/png" }, ImageTestServer::IMAGE_BYTES, "200")
    end

    def shutdown
      @closed_by = Thread.current
    end
  end
end
