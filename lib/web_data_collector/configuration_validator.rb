require "uri"

module WebDataCollector
  class ConfigurationValidator
    ROOT_KEYS = %w[application source database output logging images archive delivery].freeze

    def self.validate!(settings, exports: nil, config_path: nil)
      SettingChecks.mapping!(settings, "Configuration", keys: ROOT_KEYS)
      %w[application source database output logging].each { |key| SettingChecks.mapping!(settings[key], key) }
      %w[images archive delivery].each { |key| settings[key] = { "enabled" => false } unless settings.key?(key) }
      validate_application!(settings["application"])
      validate_source!(settings["source"])
      validate_output!(settings["output"], explicit_exports: !exports.nil?)
      SettingChecks.mapping!(settings["logging"], "logging", keys: %w[path])
      SettingChecks.path!(settings["logging"]["path"], "logging.path")
      fields = settings["source"]["fields"]
      DatabaseSettings.validate!(settings["database"], fields)
      ImageSettings.validate!(settings["images"], fields)
      ArchiveSettings.validate!(settings["archive"])
      DeliverySettings.validate!(settings["delivery"], archive: settings["archive"])
      definitions = exports || settings["output"]["formats"].map do |format|
        { format: format, path: File.join(settings["output"]["directory"], "movies.#{format}") }
      end
      validate_exports!(definitions)
      if exports && exports.map { |definition| definition[:format] } != settings["output"]["formats"]
        raise ArgumentError, "DSL exports do not match output.formats"
      end
      validate_paths!(settings, definitions, config_path)
      true
    end

    def self.validate_application!(application)
      SettingChecks.mapping!(application, "application", keys: %w[name log_level])
      SettingChecks.string!(application["name"], "application.name", single_line: true)
      unless %w[debug info warn error fatal].include?(application["log_level"])
        raise ArgumentError, "Unsupported application.log_level"
      end
    end

    def self.validate_source!(source)
      SettingChecks.mapping!(source, "source", keys: %w[url timeout user_agent table_selector table_index row_selector fields])
      SettingChecks.string!(source["url"], "source.url", single_line: true)
      url = URI.parse(source["url"])
      unless url.is_a?(URI::HTTP) && url.host && !url.host.empty? && (1..65_535).cover?(url.port)
        raise ArgumentError, "Invalid source URL"
      end
      timeout = source["timeout"]
      unless (timeout.is_a?(Integer) || timeout.is_a?(Float)) && timeout.finite? && timeout.positive?
        raise ArgumentError, "source.timeout must be a positive number"
      end
      SettingChecks.string!(source["user_agent"], "source.user_agent", single_line: true)
      SettingChecks.selector!(source["table_selector"], "source.table_selector")
      SettingChecks.selector!(source["row_selector"], "source.row_selector")
      unless source["table_index"].is_a?(Integer) && source["table_index"] >= 0
        raise ArgumentError, "source.table_index must be a non-negative integer"
      end
      fields = source["fields"]
      SettingChecks.mapping!(fields, "source.fields")
      raise ArgumentError, "Source fields must be defined" if fields.empty?
      fields.each do |name, definition|
        raise ArgumentError, "Source field names must be strings" unless name.is_a?(String)
        SettingChecks.field_name!(name)
        SettingChecks.mapping!(definition, "field #{name}", keys: %w[selector type attribute])
        SettingChecks.selector!(definition["selector"], "field #{name}")
        definition["type"] = "string" unless definition.key?("type")
        unless %w[string integer float url].include?(definition["type"])
          raise ArgumentError, "Unsupported field type: #{name}"
        end
        attribute = definition["attribute"]
        if !attribute.nil? && (!attribute.is_a?(String) || !attribute.match?(/\A[a-zA-Z_:][a-zA-Z0-9_:.-]*\z/))
          raise ArgumentError, "Invalid HTML attribute for field: #{name}"
        end
      end
      unless fields.key?("title") && fields.key?("url")
        raise ArgumentError, "Title and URL fields are required"
      end
      unless fields["title"]["type"] == "string" && fields["url"]["type"] == "url"
        raise ArgumentError, "Title must have type string and URL must have type url"
      end
    rescue URI::InvalidURIError, URI::InvalidComponentError
      raise ArgumentError, "Invalid source URL"
    end

    def self.validate_output!(output, explicit_exports:)
      SettingChecks.mapping!(output, "output", keys: %w[directory formats])
      SettingChecks.path!(output["directory"], "output.directory", directory: true)
      formats = output["formats"]
      unless formats.is_a?(Array) && !formats.empty? && (formats - %w[json csv yaml]).empty?
        raise ArgumentError, "Unsupported export formats"
      end
      raise ArgumentError, "Duplicate output formats" if !explicit_exports && formats.uniq.size != formats.size
    end

    def self.validate_exports!(exports)
      raise ArgumentError, "At least one export is required" unless exports.is_a?(Array) && !exports.empty?
      exports.each do |definition|
        unless definition.is_a?(Hash) && (definition.keys - %i[format path]).empty? &&
               %w[json csv yaml].include?(definition[:format])
          raise ArgumentError, "Invalid export definition or unsupported format"
        end
        SettingChecks.path!(definition[:path], "Export path")
      end
    end

    def self.validate_paths!(settings, exports, config_path)
      files = [["logging.path", settings["logging"]["path"]]]
      files << ["database.path", settings["database"]["path"]] if settings["database"]["adapter"] == "sqlite"
      files << ["archive.path", settings["archive"]["path"]] if settings["archive"]["enabled"]
      files << ["configuration file", config_path] if config_path
      files.concat(exports.map.with_index { |definition, index| ["export #{index + 1}", definition[:path]] })
      directories = [["output.directory", settings["output"]["directory"]]]
      if settings["images"]["enabled"]
        directory = settings["images"]["directory"]
        SettingChecks.path!(File.join(directory, "manifest.json"), "Image manifest")
        files << ["image manifest", File.join(directory, "manifest.json")]
        directories << ["images.directory", directory]
      end
      if settings["delivery"]["enabled"]
        directories << ["delivery.spool_directory", settings["delivery"]["spool_directory"]]
      end
      canonical_files = files.map { |label, path| [label, SettingChecks.path_key(path)] }
      canonical_files.combination(2) do |(left, left_path), (right, right_path)|
        if left_path == right_path || left_path.start_with?("#{right_path}/") || right_path.start_with?("#{left_path}/")
          raise ArgumentError, "Conflicting file paths: #{left} and #{right}"
        end
      end
      directories.each do |label, path|
        directory = SettingChecks.path_key(path)
        canonical_files.each do |file_label, file|
          if directory == file || directory.start_with?("#{file}/")
            raise ArgumentError, "Conflicting paths: #{label} and #{file_label}"
          end
        end
      end
    end
  end
end
