require "json"
require "fileutils"
require "digest"
require "securerandom"
require "tempfile"

module WebDataCollector
  class DeliveryStore
    attr_reader :directory

    def self.create(archive_path, settings)
      unless archive_path.is_a?(String) && File.file?(archive_path) && File.extname(archive_path).downcase == ".zip"
        raise ArgumentError, "Mail attachment must be an existing ZIP archive"
      end
      root = File.expand_path(settings.fetch("spool_directory")).encode(Encoding::UTF_8)
      FileUtils.mkdir_p(root)
      id = SecureRandom.hex(12)
      store = new(File.join(root, id))
      Dir.mkdir(store.directory)
      FileUtils.copy_file(archive_path, store.archive_path)
      store.write_json("delivery.json", {
        "id" => id, "settings" => settings,
        "filename" => File.basename(archive_path).encode(Encoding::UTF_8),
        "sha256" => Digest::SHA256.file(store.archive_path).hexdigest
      })
      store.write_status("queued", attempts: 0)
      store
    end

    def initialize(directory)
      @directory = File.expand_path(directory).encode(Encoding::UTF_8)
    end

    def archive_path
      File.join(@directory, "archive.zip")
    end

    def metadata
      JSON.parse(File.read(File.join(@directory, "delivery.json"), encoding: "UTF-8"))
    end

    def status
      JSON.parse(File.read(File.join(@directory, "status.json"), encoding: "UTF-8"))
    end

    def write_status(state, attempts:, error: nil)
      write_json("status.json", {
        "state" => state, "attempts" => attempts,
        "updated_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"), "error" => error
      })
    end

    def with_lock
      File.open(File.join(@directory, "delivery.lock"), "a") do |lock|
        lock.flock(File::LOCK_EX)
        begin
          yield
        ensure
          lock.flock(File::LOCK_UN)
        end
      end
    end

    def write_json(filename, data)
      Tempfile.create(["delivery-", ".json"], @directory) do |temporary|
        temporary_path = temporary.path
        temporary.write(JSON.pretty_generate(data).encode(Encoding::UTF_8))
        temporary.close
        File.rename(temporary_path, File.join(@directory, filename))
      end
    end
  end
end
