module WebDataCollector
  class DeliverySettings
    def self.validate!(settings, archive:)
      SettingChecks.mapping!(settings, "delivery", keys: %w[enabled from to subject body spool_directory smtp])
      unless settings.is_a?(Hash) && [true, false].include?(settings["enabled"])
        raise ArgumentError, "Delivery settings must contain a boolean enabled"
      end
      return true unless settings["enabled"]

      raise ArgumentError, "Mail delivery requires an enabled ZIP archive" unless archive&.fetch("enabled", false)
      %w[from to].each do |key|
        value = settings[key]
        unless value.is_a?(String) && value.match?(/\A[^@\s<>\0]+@[^@\s<>\0]+\.[^@\s<>\0]+\z/)
          raise ArgumentError, "Delivery #{key} must be one email address"
        end
      end
      subject = settings["subject"]
      unless subject.is_a?(String) && !subject.strip.empty? && !subject.match?(/[\r\n\0]/)
        raise ArgumentError, "Delivery subject must be a non-empty single line"
      end
      unless settings["body"].nil? || settings["body"].is_a?(String)
        raise ArgumentError, "Delivery body must be text"
      end
      directory = settings["spool_directory"]
      unless directory.is_a?(String) && !directory.strip.empty? && !directory.include?("\0") &&
             (!File.exist?(directory) || File.directory?(directory))
        raise ArgumentError, "Delivery spool_directory must be a directory path"
      end

      smtp = settings["smtp"]
      raise ArgumentError, "Delivery SMTP settings must be a mapping" unless smtp.is_a?(Hash)
      SettingChecks.mapping!(smtp, "delivery.smtp", keys: %w[address port domain tls authentication username_env password_env open_timeout read_timeout])
      SettingChecks.path!(directory, "Delivery spool_directory", directory: true)
      %w[address domain].each do |key|
        value = smtp[key]
        unless value.is_a?(String) && !value.empty? && !value.match?(/[\s\0]/)
          raise ArgumentError, "SMTP #{key} is required and cannot contain whitespace"
        end
      end
      unless smtp["port"].is_a?(Integer) && (1..65_535).cover?(smtp["port"])
        raise ArgumentError, "SMTP port must be an integer between 1 and 65535"
      end
      unless %w[none starttls ssl].include?(smtp["tls"])
        raise ArgumentError, "SMTP tls must be none, starttls or ssl"
      end
      authentication = smtp["authentication"]
      unless %w[none plain login cram_md5].include?(authentication)
        raise ArgumentError, "Unsupported SMTP authentication"
      end
      if smtp.key?("password") || smtp.key?("user_name")
        raise ArgumentError, "Use SMTP username_env and password_env instead of credentials in configuration"
      end
      if authentication != "none"
        %w[username_env password_env].each do |key|
          variable = smtp[key]
          unless variable.is_a?(String) && variable.match?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
            raise ArgumentError, "SMTP #{key} must name an environment variable"
          end
          raise ArgumentError, "Missing SMTP environment variable: #{variable}" if ENV[variable].to_s.empty?
        end
      end
      %w[open_timeout read_timeout].each do |key|
        value = smtp.fetch(key, 10)
        unless (value.is_a?(Integer) || value.is_a?(Float)) && value.finite? && value.positive?
          raise ArgumentError, "SMTP #{key} must be a positive number"
        end
      end
      BackgroundQueue.redis_options
      BackgroundQueue.queue_name
      true
    end
  end
end
