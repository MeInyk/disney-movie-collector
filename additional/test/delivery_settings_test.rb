require "./test/test_helper"
require "./additional/test/support/mail_delivery_helper"

class DeliverySettingsTest < Minitest::Test
  include MailDeliveryHelper

  def setup
    prepare_mail_delivery
  end

  def teardown
    remove_mail_delivery
  end

  def validate(settings = @settings["delivery"], archive = @settings["archive"])
    WebDataCollector::DeliverySettings.validate!(settings, archive: archive)
  end

  def test_disabled_delivery_and_backwards_compatible_configuration
    assert validate({ "enabled" => false }, { "enabled" => false })
    @settings.delete("delivery")
    path = File.join(@directory, "old.yml")
    File.write(path, YAML.dump(@settings))
    assert_equal({ "enabled" => false }, WebDataCollector::Configurator.new(path)[:delivery])
  end

  def test_archive_is_required_and_addresses_and_subject_are_validated
    assert_raises(ArgumentError) { validate(@settings["delivery"], { "enabled" => false }) }
    { "enabled" => "true", "to" => "bad", "from" => "me@example.test\r\nBcc: other@example.test",
      "subject" => "hello\nworld", "spool_directory" => "", "body" => 10 }.each do |key, value|
      invalid = @settings["delivery"].merge(key => value)
      assert_raises(ArgumentError, key) { validate(invalid) }
    end
  end

  def test_invalid_smtp_settings
    { "port" => 0, "address" => "bad host", "domain" => "", "tls" => "auto",
      "authentication" => "custom", "open_timeout" => 0, "read_timeout" => Float::INFINITY,
      "password" => "do not store this" }.each do |key, value|
      invalid = Marshal.load(Marshal.dump(@settings["delivery"]))
      invalid["smtp"][key] = value
      assert_raises(ArgumentError, key) { validate(invalid) }
    end
  end

  def test_authenticated_smtp_resolves_only_named_environment_variables
    smtp = @settings["delivery"]["smtp"]
    smtp.merge!("authentication" => "login", "tls" => "starttls",
                "username_env" => "COLLECTOR_TEST_SMTP_USER", "password_env" => "COLLECTOR_TEST_SMTP_PASSWORD")
    old_user = ENV["COLLECTOR_TEST_SMTP_USER"]
    old_password = ENV["COLLECTOR_TEST_SMTP_PASSWORD"]
    ENV["COLLECTOR_TEST_SMTP_USER"] = "test-user"
    ENV.delete("COLLECTOR_TEST_SMTP_PASSWORD")
    error = assert_raises(ArgumentError) { validate }
    assert_includes error.message, "COLLECTOR_TEST_SMTP_PASSWORD"
    ENV["COLLECTOR_TEST_SMTP_PASSWORD"] = "test-secret"
    assert validate
  ensure
    ENV["COLLECTOR_TEST_SMTP_USER"] = old_user
    ENV["COLLECTOR_TEST_SMTP_PASSWORD"] = old_password
  end

  def test_dsl_configuration_is_validated_before_execution
    pipeline = WebDataCollector::Dsl::Pipeline.new("Mail test")
    pipeline.source("https://example.test/movies")
    pipeline.extract("table", rows: "tr")
    pipeline.field(:title, selector: "th")
    pipeline.field(:url, selector: "a", attribute: "href", type: :url)
    pipeline.save_to(:sqlite, path: File.join(@directory, "movies.sqlite3"), table: "movies", unique_field: :url)
    pipeline.export(:json, path: File.join(@directory, "movies.json"))
    delivery = @settings["delivery"]
    pipeline.email_archive(to: delivery["to"], from: delivery["from"], subject: delivery["subject"],
                           smtp: delivery["smtp"].transform_keys(&:to_sym),
                           spool_directory: delivery["spool_directory"])
    assert_raises(ArgumentError) { WebDataCollector::Dsl::Validator.validate!(pipeline) }
    pipeline.archive(path: @archive_path)
    assert WebDataCollector::Dsl::Validator.validate!(pipeline)
    assert_equal delivery["smtp"], pipeline.settings["delivery"]["smtp"]
  end

  def test_queue_environment_is_validated_before_running_the_pipeline
    old_redis = ENV["REDIS_URL"]
    old_queue = ENV["MAIL_QUEUE"]
    ENV["REDIS_URL"] = "https://example.test/redis"
    assert_raises(ArgumentError) { validate }
    ENV["REDIS_URL"] = "redis://127.0.0.1:6380/0"
    ENV["MAIL_QUEUE"] = "invalid queue"
    assert_raises(ArgumentError) { validate }
  ensure
    ENV["REDIS_URL"] = old_redis
    ENV["MAIL_QUEUE"] = old_queue
  end
end
