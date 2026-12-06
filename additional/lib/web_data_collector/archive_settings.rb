module WebDataCollector
  class ArchiveSettings
    def self.validate!(settings)
      SettingChecks.mapping!(settings, "archive", keys: %w[enabled path])
      unless [true, false].include?(settings["enabled"])
        raise ArgumentError, "Archive enabled must be true or false"
      end
      return true unless settings["enabled"]

      path = settings["path"]
      SettingChecks.path!(path, "Archive path")
      unless File.extname(path).downcase == ".zip"
        raise ArgumentError, "Archive path must be a non-empty .zip file path"
      end

      true
    end
  end
end
