require "thread"

module WebDataCollector
  module Dsl
    class Runner
      def initialize(pipeline)
        @pipeline = pipeline
        @execution_mutex = Mutex.new
      end

      def run
        unless @execution_mutex.try_lock
          raise ThreadError, "This DSL runner is already running"
        end
        begin
          perform_run
        ensure
          @execution_mutex.unlock
        end
      end

      def run_async
        AsyncTask.start { run }
      end

      private

      def perform_run
        database = nil
        logger = nil

        Validator.validate!(@pipeline)
        @config = @pipeline.settings.transform_keys(&:to_sym)

        logger = AppLogger.create(@config)
        logger.info("DSL pipeline started: #{@pipeline.name}")

        parser = SimpleWebsiteParser.new(@config, logger)
        collection = parser.parse
        parser_report = parser.diagnostics if parser.respond_to?(:diagnostics)

        received = collection.size

        @pipeline.filters.each do |condition|
          collection = collection.filter(&condition)
        end

        logger.info("Received records: #{received}")
        logger.info("Filtered records: #{collection.size}")

        database = DatabaseFactory.build(@config, logger)

        saved = database.save(collection)
        total = database.count

        images = ImageDownloader.new(@config, logger).download(collection)

        export_paths = @pipeline.exports.map do |definition|
          exporter = case definition[:format]
                     when "json"
                       Exporters::JsonExporter.new
                     when "csv"
                       Exporters::CsvExporter.new
                     when "yaml"
                       Exporters::YamlExporter.new
                     end

          exporter.export(collection, definition[:path])

          logger.info("Exported file: #{definition[:path]}")
          definition[:path]
        end

        archive_path = ZipArchive.new(@config, logger).create(
          export_paths: export_paths, image_manifest: images[:manifest]
        )
        mail_job_id = ArchiveDelivery.new(@config, logger).enqueue(archive_path)

        puts "Pipeline: #{@pipeline.name}"
        puts "Received records: #{received}"
        puts "Filtered records: #{collection.size}"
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

        logger.info("DSL pipeline completed successfully")

        collection

      rescue StandardError => e
        logger&.error("DSL pipeline error: #{e.message}")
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
end
