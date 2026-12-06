require "json"
require "fileutils"

module WebDataCollector
  module Exporters
    class JsonExporter
      def export(collection, path)
        FileUtils.mkdir_p(File.dirname(path))

        File.write(
          path,
          JSON.pretty_generate(collection.to_a),
          encoding: "UTF-8"
        )

        path
      end
    end
  end
end