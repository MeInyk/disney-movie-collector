module WebDataCollector
  module Dsl
    class Validator
      def self.validate!(pipeline)
        raise ArgumentError, "Expected a DSL Pipeline" unless pipeline.is_a?(Pipeline)
        SettingChecks.string!(pipeline.name, "Pipeline name", single_line: true)
        raise ArgumentError, "At least one export is required" unless pipeline.exports.is_a?(Array) && !pipeline.exports.empty?
        unless pipeline.filters.is_a?(Array) && pipeline.filters.all? { |filter| filter.is_a?(Proc) }
          raise ArgumentError, "DSL filters must be Ruby blocks"
        end
        ConfigurationValidator.validate!(pipeline.settings, exports: pipeline.exports)
      end

      def self.validate_selector!(selector)
        SettingChecks.selector!(selector, "DSL selector")
      end

      def self.validate_identifier!(name)
        SettingChecks.field_name!(name)
      end
    end
  end
end
