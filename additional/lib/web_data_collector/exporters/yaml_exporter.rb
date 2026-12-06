require "yaml"
require "fileutils"

module WebDataCollector
  module Exporters
    class YamlExporter
      def export(collection, path)
        FileUtils.mkdir_p(File.dirname(path))

        records = collection.to_a.map do |record|
          record.transform_keys(&:to_s)
        end

        File.write(path, YAML.dump(records), encoding: "UTF-8")

        path
      end
    end
  end
end
