require "logger"
require "fileutils"

module WebDataCollector
  class AppLogger
    def self.create(config)
      path = config[:logging]["path"]

      FileUtils.mkdir_p(File.dirname(path))

      logger = Logger.new(path)

      levels = {
        "debug" => Logger::DEBUG,
        "info" => Logger::INFO,
        "warn" => Logger::WARN,
        "error" => Logger::ERROR,
        "fatal" => Logger::FATAL
      }

      level = config[:application]["log_level"]

      logger.level = levels.fetch(level, Logger::INFO)

      logger.formatter = proc do |severity, datetime, _progname, message|
        "#{datetime.strftime('%Y-%m-%d %H:%M:%S')} [#{severity}] #{message}\n"
      end

      logger
    end
  end
end