require "zip"
require "json"
require "fileutils"
require "tempfile"

Zip.unicode_names = true

module WebDataCollector
  class ZipArchive
    def initialize(config, logger = nil)
      @settings = config[:archive] || { "enabled" => false }
      @logger = logger
      ArchiveSettings.validate!(@settings)
    end

    def create(export_paths:, image_manifest: nil)
      return nil unless @settings["enabled"]
      raise ArgumentError, "Archive export paths must be an array" unless export_paths.is_a?(Array)

      files = {}
      sources = {}
      export_paths.each { |path| register_file(files, sources, path, "exports") }
      manifest = image_manifest ? collect_images(image_manifest, files, sources) : nil
      raise ArgumentError, "Archive has no files" if files.empty? && manifest.nil?

      path = @settings["path"]
      inputs = files.values
      inputs << source_file(image_manifest) if image_manifest
      destination = canonical_key(File.expand_path(path))
      if inputs.any? { |input| canonical_key(input) == destination }
        raise ArgumentError, "Archive destination cannot replace an input file"
      end

      FileUtils.mkdir_p(File.dirname(path))
      Tempfile.create(["archive-", ".zip"], File.dirname(path)) do |temporary|
        temporary_path = temporary.path
        temporary.close
        Zip::OutputStream.open(temporary_path) do |zip|
          files.each do |name, source|
            zip.put_next_entry(name)
            File.open(source, "rb") do |input|
              while (chunk = input.read(64 * 1024))
                zip.write(chunk)
              end
            end
          end
          if manifest
            zip.put_next_entry("images/manifest.json")
            zip.write(JSON.pretty_generate(manifest))
          end
        end
        File.rename(temporary_path, path)
      end

      @logger&.info("Archive created: #{path} (#{files.size + (manifest ? 1 : 0)} files)")
      path
    rescue StandardError => e
      @logger&.error("Archive creation error: #{e.message}")
      raise
    end

    private

    def collect_images(manifest_path, files, sources)
      manifest_path = source_file(manifest_path)
      manifest = JSON.parse(File.read(manifest_path, encoding: "UTF-8"))
      unless manifest.is_a?(Hash) && manifest["images"].is_a?(Array)
        raise ArgumentError, "Invalid image manifest"
      end
      root = canonical_key(File.realpath(File.dirname(manifest_path)))
      root = "#{root}/" unless root.end_with?("/")

      manifest["images"] = manifest["images"].map do |record|
        unless record.is_a?(Hash) && %w[downloaded cached missing failed].include?(record["status"])
          raise ArgumentError, "Invalid image manifest record"
        end
        entry = record.dup
        if %w[downloaded cached].include?(entry["status"])
          image = source_file(entry["path"])
          unless canonical_key(image).start_with?(root)
            raise ArgumentError, "Image path is outside the manifest directory"
          end
          entry["path"] = register_file(files, sources, image, "images")
        else
          entry["path"] = nil
        end
        entry
      end
      manifest
    end

    def register_file(files, sources, path, prefix)
      source = source_file(path)
      key = [prefix, canonical_key(source)]
      return sources[key] if sources.key?(key)

      basename = File.basename(source).tr("\\", "_")
      name = "#{prefix}/#{basename}"
      used = files.keys.map(&:downcase) + ["images/manifest.json"]
      sequence = 2
      while used.include?(name.downcase)
        name = "#{prefix}/#{sequence}_#{basename}"
        sequence += 1
      end
      files[name] = source
      sources[key] = name
      name
    end

    def source_file(path)
      unless path.is_a?(String) && !path.empty? && !path.include?("\0") && File.file?(path)
        raise ArgumentError, "Archive input file does not exist: #{path}"
      end
      File.realpath(path).encode(Encoding::UTF_8)
    end

    def canonical_key(path)
      normalized = path.encode(Encoding::UTF_8).tr("\\", "/")
      File::ALT_SEPARATOR ? normalized.downcase : normalized
    end
  end
end
