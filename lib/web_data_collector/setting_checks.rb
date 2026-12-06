require "nokogiri"

module WebDataCollector
  module SettingChecks
    def self.mapping!(value, label, keys: nil)
      raise ArgumentError, "#{label} must be a mapping" unless value.is_a?(Hash)
      unknown = keys ? value.keys.reject { |key| key.is_a?(String) && keys.include?(key) } : []
      unless unknown.empty?
        raise ArgumentError, "Unknown parameter in #{label}: #{unknown.join(', ')}"
      end
      value
    end

    def self.string!(value, label, single_line: false)
      unless value.is_a?(String) && !value.strip.empty? && !value.include?("\0") &&
             (!single_line || !value.match?(/[\r\n]/))
        raise ArgumentError, "#{label} must be a non-empty #{single_line ? 'single-line ' : ''}string"
      end
      value
    end

    def self.field_name!(name)
      unless (name.is_a?(String) || name.is_a?(Symbol)) && name.to_s.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/)
        raise ArgumentError, "Invalid field name"
      end
      methods = Item.instance_methods + Item.private_instance_methods + Item.protected_instance_methods
      if methods.include?(name.to_sym) || methods.include?("#{name}=".to_sym)
        raise ArgumentError, "Field name is reserved by Item: #{name}"
      end
      name.to_s
    end

    def self.selector!(value, label)
      string!(value, label)
      Nokogiri::CSS.xpath_for(value)
      true
    rescue Nokogiri::CSS::SyntaxError
      raise ArgumentError, "Invalid CSS selector: #{label}"
    end

    def self.path!(value, label, directory: false)
      string!(value, label)
      if !directory && (value.end_with?("/", "\\") || %w[. ..].include?(value.tr("\\", "/").split("/").last))
        raise ArgumentError, "#{label} must point to a file"
      end
      expanded = File.expand_path(value).encode(Encoding::UTF_8)
      if File::ALT_SEPARATOR
        value.tr("\\", "/").split("/").each do |part|
          next if part.empty? || %w[. ..].include?(part) || part.match?(/\A[A-Za-z]:\z/)
          if part.match?(/[<>:"|?*\x00-\x1f]/) || part.end_with?(".", " ") ||
             part.match?(/\A(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|\z)/i)
            raise ArgumentError, "Invalid Windows path: #{label}"
          end
        end
      end
      if File.exist?(expanded) && (directory ? !File.directory?(expanded) : !File.file?(expanded))
        raise ArgumentError, "#{label} points to a #{directory ? 'file' : 'directory'}"
      end
      ancestor = File.dirname(expanded)
      ancestor = File.dirname(ancestor) until File.exist?(ancestor) || File.dirname(ancestor) == ancestor
      raise ArgumentError, "#{label} has a parent that is not a directory" unless File.directory?(ancestor)
      expanded
    end

    def self.path_key(path)
      expanded = File.expand_path(path).encode(Encoding::UTF_8)
      suffix = []
      existing = expanded
      until File.exist?(existing) || File.dirname(existing) == existing
        suffix.unshift(File.basename(existing))
        existing = File.dirname(existing)
      end
      resolved = File.exist?(existing) ? File.realpath(existing).encode(Encoding::UTF_8) : existing
      key = File.join(resolved, *suffix).tr("\\", "/")
      File::ALT_SEPARATOR ? key.downcase : key
    end
  end
end
