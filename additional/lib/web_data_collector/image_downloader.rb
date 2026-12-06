require "mechanize"
require "uri"
require "digest"
require "fileutils"
require "tempfile"
require "json"

module WebDataCollector
  class ImageDownloader
    CONTENT_TYPES = {
      "image/jpeg" => ".jpg", "image/png" => ".png", "image/gif" => ".gif",
      "image/webp" => ".webp", "image/avif" => ".avif", "image/svg+xml" => ".svg"
    }.freeze

    RunContext = Struct.new(:directory, :limiter, :file_locks, :file_locks_mutex, keyword_init: true)
    private_constant :RunContext

    def initialize(config, logger = nil)
      @settings = config[:images] || { "enabled" => false }
      @source = config[:source]
      @logger = logger
      ImageSettings.validate!(@settings, @source["fields"])
    end

    def download(collection)
      summary = { downloaded: 0, cached: 0, missing: 0, failed: 0, workers: 0, manifest: nil }
      return summary unless @settings["enabled"]

      directory = @settings["directory"]
      FileUtils.mkdir_p(directory)
      items = collection.each.to_a
      workers = @settings.fetch("workers", 1)
      summary[:workers] = [workers, items.size].min
      context = RunContext.new(
        directory: directory, limiter: RequestLimiter.new(@settings.fetch("delay", 0.5)),
        file_locks: {}, file_locks_mutex: Mutex.new
      )
      @logger&.info("Image workers: #{summary[:workers]}")

      records = ThreadPool.new(size: workers).map(
        items,
        setup: ->(index) { build_agent("image-download-#{context.object_id}-#{index}", context.limiter) },
        cleanup: ->(agent) { agent.shutdown }
      ) do |item, agent|
        download_item(item, agent, context)
      end
      records.each { |entry| summary[entry.fetch("status").to_sym] += 1 }
      manifest = File.join(directory, "manifest.json")
      atomic_write(manifest, JSON.pretty_generate("summary" => summary.reject { |key, _| key == :manifest }, "images" => records))
      summary[:manifest] = manifest
      @logger&.info("Images: downloaded=#{summary[:downloaded]}, cached=#{summary[:cached]}, missing=#{summary[:missing]}, failed=#{summary[:failed]}")
      @logger&.info("Image manifest: #{manifest}")
      summary
    end

    private

    def download_item(item, agent, context)
      entry = { "record_url" => item[:url], "image_url" => nil, "path" => nil }
      image_url = resolve_image_url(item, agent)
      unless image_url
        entry["status"] = "missing"
        @logger&.warn("Image not found for #{entry['record_url']}")
        return entry
      end
      entry["image_url"] = image_url.to_s
      basename = Digest::SHA256.hexdigest(image_url.to_s)
      lock = context.file_locks_mutex.synchronize do
        context.file_locks[basename] ||= Mutex.new
      end
      lock.synchronize do
        cached = CONTENT_TYPES.values.map { |extension| File.join(context.directory, "#{basename}#{extension}") }
                              .find { |path| File.file?(path) && File.size(path).positive? }
        return entry.merge("status" => "cached", "path" => cached) if cached

        image = agent.get(image_url)
        content_type = image["content-type"].to_s.split(";", 2).first.to_s.strip.downcase
        extension = CONTENT_TYPES[content_type]
        raise "Unsupported image content type: #{content_type}" unless extension
        raise "Image response is empty" if image.body.nil? || image.body.empty?

        path = File.join(context.directory, "#{basename}#{extension}")
        atomic_write(path, image.body)
        @logger&.info("Downloaded image: #{path}")
        entry.merge("status" => "downloaded", "path" => path)
      end
    rescue StandardError => e
      entry ||= { "record_url" => nil, "image_url" => nil, "path" => nil }
      @logger&.warn("Image download failed for #{entry['record_url']}: #{e.message}")
      entry.merge("status" => "failed", "error" => e.message)
    end

    def resolve_image_url(item, agent)
      if @settings["url_field"]
        value = item[@settings["url_field"]]
        return nil if value.nil? || value.to_s.strip.empty?

        return http_uri(value, @source["url"])
      end

      page_url = http_uri(item[@settings.fetch("page_field", "url")], @source["url"])
      page = agent.get(page_url)
      raise "Image source page is not HTML" unless page.respond_to?(:at_css)

      element = page.at_css(@settings["selector"])
      value = element&.[](@settings.fetch("attribute", "src"))
      return nil if value.nil? || value.strip.empty?

      http_uri(value, page.uri.to_s)
    end

    def http_uri(value, base)
      unless value.is_a?(String) && !value.strip.empty?
        raise ArgumentError, "Image URL must be a non-empty string"
      end
      uri = URI.join(base.to_s, value.strip)
      unless uri.is_a?(URI::HTTP) && uri.host
        raise ArgumentError, "Only HTTP and HTTPS image URLs are supported"
      end
      uri
    end

    def build_agent(connection_name, limiter)
      agent = Mechanize.new(connection_name)
      begin
        agent.user_agent = @source.fetch("user_agent", "WebDataCollector/1.0")
        agent.open_timeout = @settings.fetch("timeout", 15)
        agent.read_timeout = @settings.fetch("timeout", 15)
        agent.pre_connect_hooks << ->(_agent, _request) { limiter.wait }
        agent
      rescue StandardError
        agent.shutdown
        raise
      end
    end

    def atomic_write(path, content)
      Tempfile.create(["image-download-", ".tmp"], File.dirname(path)) do |file|
        file.binmode
        file.write(content)
        temporary_path = file.path
        file.close
        File.rename(temporary_path, path)
      end
    end
  end
end
