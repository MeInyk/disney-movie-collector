module WebDataCollector
  ROOT = File.expand_path("./lib/web_data_collector")
  ADDITIONAL_ROOT = File.expand_path("./additional/lib/web_data_collector")

  autoload :Item, "#{ROOT}/item"
  autoload :ItemCollection, "#{ROOT}/item_collection"
  autoload :Configurator, "#{ROOT}/configurator"
  autoload :SettingChecks, "#{ROOT}/setting_checks"
  autoload :ConfigurationValidator, "#{ROOT}/configuration_validator"
  autoload :FakeDataGenerator, "#{ROOT}/fake_data_generator"
  autoload :SimpleWebsiteParser, "#{ROOT}/simple_website_parser"
  autoload :DatabaseConnector, "#{ROOT}/database_connector"
  autoload :MongoDatabaseConnector, "#{ADDITIONAL_ROOT}/mongo_database_connector"
  autoload :DatabaseFactory, "#{ROOT}/database_factory"
  autoload :DatabaseSettings, "#{ROOT}/database_settings"
  autoload :AppLogger, "#{ROOT}/app_logger"
  autoload :ImageSettings, "#{ADDITIONAL_ROOT}/image_settings"
  autoload :ImageDownloader, "#{ADDITIONAL_ROOT}/image_downloader"
  autoload :ThreadPool, "#{ADDITIONAL_ROOT}/thread_pool"
  autoload :RequestLimiter, "#{ADDITIONAL_ROOT}/request_limiter"
  autoload :AsyncTask, "#{ADDITIONAL_ROOT}/async_task"
  autoload :AsyncConsole, "#{ADDITIONAL_ROOT}/async_console"
  autoload :ArchiveSettings, "#{ADDITIONAL_ROOT}/archive_settings"
  autoload :ZipArchive, "#{ADDITIONAL_ROOT}/zip_archive"
  autoload :DeliverySettings, "#{ADDITIONAL_ROOT}/delivery_settings"
  autoload :DeliveryStore, "#{ADDITIONAL_ROOT}/delivery_store"
  autoload :BackgroundQueue, "#{ADDITIONAL_ROOT}/background_queue"
  autoload :ArchiveMailer, "#{ADDITIONAL_ROOT}/archive_mailer"
  autoload :ArchiveMailJob, "#{ADDITIONAL_ROOT}/archive_mail_job"
  autoload :ArchiveDelivery, "#{ADDITIONAL_ROOT}/archive_delivery"
  autoload :Engine, "#{ROOT}/engine"

  module Exporters
    autoload :JsonExporter, "#{ROOT}/exporters/json_exporter"
    autoload :CsvExporter, "#{ADDITIONAL_ROOT}/exporters/csv_exporter"
    autoload :YamlExporter, "#{ADDITIONAL_ROOT}/exporters/yaml_exporter"
  end

  module Dsl
    autoload :Pipeline, "#{ADDITIONAL_ROOT}/dsl/pipeline"
    autoload :Validator, "#{ADDITIONAL_ROOT}/dsl/validator"
    autoload :Runner, "#{ADDITIONAL_ROOT}/dsl/runner"
  end
end
