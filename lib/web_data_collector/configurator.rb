require "yaml"

module WebDataCollector
  class Configurator
    attr_reader :settings

    def initialize(path = "config/settings.yml")
      SettingChecks.path!(path, "Configuration path")
      content = File.read(path, encoding: "UTF-8")
      stream = Psych.parse_stream(content, filename: path)
      raise ArgumentError, "Configuration must contain one YAML document" unless stream.children.size == 1
      reject_duplicate_keys!(stream)
      @settings = YAML.safe_load(content, filename: path)
      ConfigurationValidator.validate!(@settings, config_path: path)
    rescue Errno::ENOENT
      raise ArgumentError, "Configuration file not found: #{path}"
    rescue Psych::Exception => e
      raise ArgumentError, "Invalid YAML configuration: #{e.message}"
    end

    def [](key)
      @settings.fetch(key.to_s)
    end

    private

    def reject_duplicate_keys!(node)
      if node.is_a?(Psych::Nodes::Mapping)
        names = []
        node.children.each_slice(2) do |key, _value|
          next unless key.is_a?(Psych::Nodes::Scalar)
          raise ArgumentError, "Duplicate YAML key: #{key.value}" if names.include?(key.value)
          names << key.value
        end
      end
      node.children&.each { |child| reject_duplicate_keys!(child) }
    end
  end
end
