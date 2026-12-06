require "./test/test_helper"
require "minitest/mock"
require "zip"
require "json"
require "fileutils"
require "logger"
require "stringio"

class ZipArchiveTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir
    @export = File.join(@directory, "movies.json")
    File.write(@export, JSON.generate("title" => "Мавка: Лісова пісня"), encoding: "UTF-8")
    @image_directory = File.join(@directory, "images")
    FileUtils.mkdir_p(@image_directory)
    @image = File.join(@image_directory, "poster.png")
    @image_bytes = "\x89PNG\r\n\x1a\n\x00\xff".b
    File.binwrite(@image, @image_bytes)
    @manifest_path = File.join(@image_directory, "manifest.json")
    @manifest = {
      "summary" => { "downloaded" => 1, "cached" => 1, "missing" => 1, "failed" => 1 },
      "images" => [
        { "record_url" => "https://example.com/one", "status" => "downloaded", "path" => @image },
        { "record_url" => "https://example.com/two", "status" => "cached", "path" => @image },
        { "record_url" => "https://example.com/three", "status" => "missing", "path" => nil },
        { "record_url" => "https://example.com/four", "status" => "failed", "path" => nil, "error" => "404" }
      ]
    }
    write_manifest
    @path = File.join(@directory, "archives", "movies.zip")
    @config = { archive: { "enabled" => true, "path" => @path } }
    @log = StringIO.new
  end

  def teardown
    FileUtils.remove_entry(@directory) if @directory
  end

  def test_archive_contains_selected_files_and_portable_image_manifest
    File.write(File.join(@image_directory, "unrelated.png"), "Old cache")
    original_manifest = File.binread(@manifest_path)

    assert_equal @path, archiver.create(export_paths: [@export], image_manifest: @manifest_path)

    Zip::File.open(@path) do |zip|
      assert_equal %w[exports/movies.json images/manifest.json images/poster.png], zip.entries.map(&:name).sort
      assert_equal File.binread(@export), zip.read("exports/movies.json")
      assert_equal @image_bytes, zip.read("images/poster.png")
      manifest = JSON.parse(zip.read("images/manifest.json"))
      assert_equal ["images/poster.png", "images/poster.png", nil, nil], manifest["images"].map { |record| record["path"] }
      assert_equal "404", manifest["images"].last["error"]
    end
    assert_equal original_manifest, File.binread(@manifest_path)
    assert_includes @log.string, "Archive created"
  end

  def test_repeated_creation_replaces_the_archive_instead_of_appending
    archiver.create(export_paths: [@export])
    replacement = File.join(@directory, "movies.csv")
    File.write(replacement, "title\nFrozen\n")

    archiver.create(export_paths: [replacement])

    Zip::File.open(@path) do |zip|
      assert_equal ["exports/movies.csv"], zip.entries.map(&:name)
      assert_equal File.binread(replacement), zip.read("exports/movies.csv")
    end
  end

  def test_duplicate_basenames_and_unicode_names_are_preserved
    second_directory = File.join(@directory, "second")
    FileUtils.mkdir_p(second_directory)
    second = File.join(second_directory, "movies.json")
    unicode = File.join(@directory, "мультфільми з даними.json")
    File.write(second, "second export")
    File.write(unicode, "Unicode filename")

    archiver.create(export_paths: [@export, second, unicode, @export])

    Zip::File.open(@path) do |zip|
      assert_equal 3, zip.entries.size
      assert_equal 3, zip.entries.map { |entry| entry.name.downcase }.uniq.size
      # Rubyzip reads names as binary strings even when the ZIP UTF-8 flag is set.
      unicode_entry = zip.entries.find do |entry|
        entry.name.dup.force_encoding(Encoding::UTF_8) == "exports/мультфільми з даними.json"
      end
      refute_nil unicode_entry
      assert_equal 0x800, unicode_entry.gp_flags & 0x800
      assert_equal "Unicode filename", zip.read(unicode_entry.name)
      assert_includes zip.entries.map { |entry| zip.read(entry.name) }, "second export"
    end
  end

  def test_disabled_archive_has_no_filesystem_side_effects
    config = { archive: { "enabled" => false } }

    assert_nil WebDataCollector::ZipArchive.new(config).create(export_paths: ["missing.json"])
    refute Dir.exist?(File.dirname(@path))
  end

  def test_relative_paths_work_from_a_cyrillic_working_directory
    directory = File.join(@directory, "каталог")
    image_directory = File.join(directory, "images")
    FileUtils.mkdir_p(image_directory)
    FileUtils.cp(@export, File.join(directory, "movies.json"))
    image_path = File.join(image_directory, "poster.png")
    FileUtils.cp(@image, image_path)
    manifest = { "images" => [{ "status" => "downloaded", "path" => image_path }] }
    File.write(File.join(image_directory, "manifest.json"), JSON.generate(manifest), encoding: "UTF-8")

    Dir.chdir(directory) do
      archiver.create(export_paths: ["movies.json"], image_manifest: "images/manifest.json")
    end

    Zip::File.open(@path) do |zip|
      assert_equal File.binread(@export), zip.read("exports/movies.json")
      assert_equal @image_bytes, zip.read("images/poster.png")
      archived_manifest = JSON.parse(zip.read("images/manifest.json"))
      assert_equal "images/poster.png", archived_manifest["images"].first["path"]
    end
  end

  def test_missing_files_and_empty_input_are_errors
    assert_raises(ArgumentError) { archiver.create(export_paths: ["missing.json"]) }
    assert_raises(ArgumentError) { archiver.create(export_paths: []) }
    assert_raises(ArgumentError) { archiver.create(export_paths: @export) }
    refute File.exist?(@path)
  end

  def test_failed_write_preserves_the_previous_archive_and_removes_temporary_files
    archiver.create(export_paths: [@export])
    original = File.binread(@path)
    failure = lambda do |temporary_path|
      File.binwrite(temporary_path, "Incomplete archive")
      raise IOError, "Cannot write ZIP"
    end

    Zip::OutputStream.stub(:open, failure) do
      assert_raises(IOError) { archiver.create(export_paths: [@export]) }
    end

    assert_equal original, File.binread(@path)
    assert_empty Dir.glob(File.join(File.dirname(@path), "archive-*.zip"))
    assert_includes @log.string, "Archive creation error"
  end

  def test_image_paths_outside_the_manifest_directory_are_rejected
    @manifest["images"].first["path"] = File.join(@image_directory, "..", "movies.json")
    write_manifest

    error = assert_raises(ArgumentError) do
      archiver.create(export_paths: [@export], image_manifest: @manifest_path)
    end

    assert_match(/outside/, error.message)
    refute File.exist?(@path)
  end

  def test_invalid_manifests_and_missing_cached_images_are_rejected
    File.write(@manifest_path, "not JSON")
    assert_raises(JSON::ParserError) do
      archiver.create(export_paths: [@export], image_manifest: @manifest_path)
    end
    [[], { "images" => "invalid" }, { "images" => [nil] },
     { "images" => [{ "status" => "cached", "path" => "missing.png" }] }].each do |manifest|
      File.write(@manifest_path, JSON.generate(manifest))
      assert_raises(ArgumentError) do
        archiver.create(export_paths: [@export], image_manifest: @manifest_path)
      end
    end
    refute File.exist?(@path)
  end

  def test_destination_cannot_overwrite_an_input_file
    input = File.join(@directory, "input.zip")
    File.write(input, "Original input")
    config = { archive: { "enabled" => true, "path" => input } }

    assert_raises(ArgumentError) do
      WebDataCollector::ZipArchive.new(config).create(export_paths: [input])
    end
    assert_equal "Original input", File.read(input)
  end

  private

  def archiver
    WebDataCollector::ZipArchive.new(@config, Logger.new(@log))
  end

  def write_manifest
    File.write(@manifest_path, JSON.generate(@manifest))
  end
end
