require "csv"
require "fileutils"

module WebDataCollector
  module Exporters
    class CsvExporter
      def export(collection, path)
        FileUtils.mkdir_p(File.dirname(path))

        records = collection.to_a
        headers = records.flat_map(&:keys).uniq

        CSV.open(path, "w", encoding: "UTF-8") do |csv|
          csv << headers

          records.each do |record|
            csv << headers.map { |header| record[header] }
          end
        end

        path
      end
    end
  end
end