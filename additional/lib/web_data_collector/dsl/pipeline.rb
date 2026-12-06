module WebDataCollector
  module Dsl
    class Pipeline
      attr_reader :name, :settings, :filters, :exports

      def initialize(name)
        @name = name

        @settings = {
          "application" => {
            "name" => name,
            "log_level" => "info"
          },
          "source" => {
            "timeout" => 15,
            "user_agent" => "DisneyMovieCollector/1.0",
            "fields" => {}
          },
          "database" => {},
          "images" => { "enabled" => false },
          "archive" => { "enabled" => false },
          "delivery" => { "enabled" => false },
          "output" => {
            "directory" => "output",
            "formats" => []
          },
          "logging" => {
            "path" => "logs/dsl_application.log"
          }
        }

        @filters = []
        @exports = []
      end

      def source(url)
        @settings["source"]["url"] = url
      end

      def extract(selector, index: 0, rows: "tr")
        @settings["source"]["table_selector"] = selector
        @settings["source"]["table_index"] = index
        @settings["source"]["row_selector"] = rows
      end

      def field(name, selector:, attribute: nil, type: :string)
        SettingChecks.field_name!(name)
        raise ArgumentError, "Duplicate field: #{name}" if @settings["source"]["fields"].key?(name.to_s)
        definition = {
          "selector" => selector,
          "type" => type.to_s
        }

        definition["attribute"] = attribute if attribute

        @settings["source"]["fields"][name.to_s] = definition
      end

      def filter(&block)
        raise ArgumentError, "Filter requires a block" unless block

        @filters << block
      end

      def save_to(adapter, unique_field:, **options)
        @settings["database"] = options.transform_keys(&:to_s).merge(
          "adapter" => adapter.to_s,
          "unique_field" => unique_field.to_s
        )
      end

      def export(format, path:)
        @exports << {
          format: format.to_s,
          path: path
        }

        @settings["output"]["formats"] << format.to_s
      end

      def download_images(directory:, selector: nil, url_field: nil, page_field: :url,
                          attribute: "src", timeout: 15, delay: 0.5, workers: 1, enabled: true)
        @settings["images"] = {
          "enabled" => enabled, "directory" => directory, "selector" => selector,
          "url_field" => url_field&.to_s, "page_field" => page_field.to_s,
          "attribute" => attribute, "timeout" => timeout, "delay" => delay, "workers" => workers
        }
      end

      def archive(path:, enabled: true)
        @settings["archive"] = { "enabled" => enabled, "path" => path }
      end

      def email_archive(to:, from:, subject:, smtp:, spool_directory: "output/mail_jobs", body: nil, enabled: true)
        raise ArgumentError, "SMTP settings must be a mapping" unless smtp.is_a?(Hash)
        @settings["delivery"] = {
          "enabled" => enabled, "to" => to, "from" => from, "subject" => subject,
          "smtp" => smtp.transform_keys(&:to_s), "spool_directory" => spool_directory
        }
        @settings["delivery"]["body"] = body unless body.nil?
      end
    end
  end
end
