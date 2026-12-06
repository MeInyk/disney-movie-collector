require "thread"

module WebDataCollector
  class Engine
    def initialize(config_path = "config/settings.yml")
      @config = Configurator.new(config_path)
      @execution_mutex = Mutex.new
    end

    def run(collection: nil)
      unless @execution_mutex.try_lock
        raise ThreadError, "This Engine is already running"
      end
      begin
        perform_run(collection: collection)
      ensure
        @execution_mutex.unlock
      end
    end

    def run_async(collection: nil)
      AsyncTask.start { run(collection: collection) }
    end

    private

    def perform_run(collection: nil)
      database = nil
      logger = nil
      logger = AppLogger.create(@config)

      logger.info("Application started")
      logger.info("Source: #{@config[:source]['url']}")

      if collection
        logger.info("Using supplied test collection")
      else
        parser = SimpleWebsiteParser.new(@config, logger)
        collection = parser.parse
      end
      parser_report = parser.diagnostics if parser&.respond_to?(:diagnostics)

      received = collection.size

      logger.info("Received records: #{received}")

      collection = collection.filter do |item|
        !item.title.to_s.strip.empty? &&
          !item.url.to_s.strip.empty?
      end

      logger.info("Valid records: #{collection.size}")

      database = DatabaseFactory.build(@config, logger)

      saved = database.save(collection)
      total = database.count

      images = ImageDownloader.new(@config, logger).download(collection)

      directory = @config[:output]["directory"]
      formats = @config[:output]["formats"]

      export_paths = formats.map do |format|
        exporter = case format
                   when "json"
                     Exporters::JsonExporter.new
                   when "csv"
                     Exporters::CsvExporter.new
                   when "yaml"
                     Exporters::YamlExporter.new
                   end

        path = File.join(directory, "movies.#{format}")

        exporter.export(collection, path)

        logger.info("Exported file: #{path}")
        path
      end

      archive_path = ZipArchive.new(@config, logger).create(
        export_paths: export_paths, image_manifest: images[:manifest]
      )
      mail_job_id = ArchiveDelivery.new(@config, logger).enqueue(archive_path)

      puts "Received records: #{received}"
      puts "Valid records: #{collection.size}"
      puts "Saved records: #{saved}"
      puts "Database records: #{total}"
      if parser_report && parser_report[:warnings].positive?
        puts "Parser skipped rows: #{parser_report[:skipped]}"
        puts "Parser field warnings: #{parser_report[:warnings]} (see log for details)"
      end
      puts "Archive: #{archive_path}" if archive_path
      puts "Mail job queued: #{mail_job_id}" if mail_job_id
      if images[:manifest]
        puts "Images downloaded: #{images[:downloaded]}"
        puts "Images cached: #{images[:cached]}"
        puts "Images missing: #{images[:missing]}"
        puts "Images failed: #{images[:failed]}"
      end

      logger.info("Application completed successfully")

      collection
    rescue StandardError => e
      logger&.error("Application error: #{e.message}")
      logger&.debug(e.backtrace.join("\n"))
      raise
    ensure
      begin
        database&.close
      ensure
        logger&.close
      end
    end
  end
end
