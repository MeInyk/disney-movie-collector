require "nokogiri"

module WebDataCollector
  class ImageSettings
    def self.validate!(settings, fields)
      SettingChecks.mapping!(settings, "images", keys: %w[enabled directory selector url_field page_field attribute timeout delay workers])
      unless [true, false].include?(settings["enabled"])
        raise ArgumentError, "Images enabled must be true or false"
      end
      return true unless settings["enabled"]

      SettingChecks.path!(settings["directory"], "Images directory", directory: true)

      workers = settings.fetch("workers", 1)
      unless workers.is_a?(Integer) && workers.between?(1, 32)
        raise ArgumentError, "Image workers must be an integer between 1 and 32"
      end

      unless settings["url_field"].nil?
        unless fields.key?(settings["url_field"])
          raise ArgumentError, "Unknown image URL field"
        end
        raise ArgumentError, "Use either image url_field or selector" unless settings["selector"].nil?
      else
        unless fields.key?(settings.fetch("page_field", "url"))
          raise ArgumentError, "Unknown image page field"
        end
        selector = settings["selector"]
        unless selector.is_a?(String) && !selector.strip.empty?
          raise ArgumentError, "Image CSS selector is required"
        end
        begin
          Nokogiri::CSS.xpath_for(selector)
        rescue Nokogiri::CSS::SyntaxError
          raise ArgumentError, "Invalid image CSS selector"
        end
        attribute = settings.fetch("attribute", "src")
        unless attribute.is_a?(String) && attribute.match?(/\A[a-zA-Z_:][a-zA-Z0-9_:.-]*\z/)
          raise ArgumentError, "Invalid image attribute"
        end
      end

      { "timeout" => 15, "delay" => 0.5 }.each do |key, default|
        value = settings.fetch(key, default)
        minimum_valid = (value.is_a?(Integer) || value.is_a?(Float)) &&
                        value.finite? && (key == "timeout" ? value.positive? : value >= 0)
        raise ArgumentError, "Invalid images #{key}" unless minimum_valid
      end

      true
    end
  end
end
