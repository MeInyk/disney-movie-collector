require "pony"
require "digest"

module WebDataCollector
  class ArchiveMailer
    def deliver(store)
      metadata = store.metadata
      settings = metadata.fetch("settings")
      DeliverySettings.validate!(settings, archive: { "enabled" => true })
      bytes = File.binread(store.archive_path)
      unless Digest::SHA256.hexdigest(bytes) == metadata.fetch("sha256")
        raise IOError, "Queued archive checksum does not match"
      end

      smtp = settings.fetch("smtp")
      options = {
        address: smtp.fetch("address"), port: smtp.fetch("port"), domain: smtp.fetch("domain"),
        open_timeout: smtp.fetch("open_timeout", 10), read_timeout: smtp.fetch("read_timeout", 10),
        enable_starttls_auto: false, enable_starttls: smtp["tls"] == "starttls" ? :always : false,
        ssl: smtp["tls"] == "ssl", openssl_verify_mode: "peer"
      }
      if smtp["authentication"] != "none"
        options.merge!(
          authentication: smtp.fetch("authentication").to_sym,
          user_name: ENV.fetch(smtp.fetch("username_env")), password: ENV.fetch(smtp.fetch("password_env"))
        )
      end
      Pony.mail(
        from: settings.fetch("from"), to: settings.fetch("to"), subject: settings.fetch("subject"),
        body: settings.fetch("body", "Архів результатів збирання даних додано до листа."),
        charset: "UTF-8", text_part_charset: "UTF-8", via: :smtp, via_options: options,
        message_id: "<#{metadata.fetch('id')}@web-data-collector.local>",
        attachments: { metadata.fetch("filename") => bytes }
      )
    end
  end
end
