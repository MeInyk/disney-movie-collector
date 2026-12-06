require "yaml"
require "fileutils"
require "zip"

module MailDeliveryHelper
  def prepare_mail_delivery
    @directory = Dir.mktmpdir
    @settings = YAML.safe_load_file("additional/config/settings_mailpit.yml")
    @settings["delivery"]["spool_directory"] = File.join(@directory, "mail_jobs")
    @archive_path = File.join(@directory, "мультфільми.zip")
    Zip::OutputStream.open(@archive_path) do |zip|
      zip.put_next_entry("movies.json")
      zip.write('{"title":"Мавка: Лісова пісня"}')
    end
    @config = @settings.transform_keys(&:to_sym)
  end

  def create_delivery_store
    WebDataCollector::DeliveryStore.create(@archive_path, @settings.fetch("delivery"))
  end

  def remove_mail_delivery
    FileUtils.remove_entry(@directory) if @directory
  end
end
