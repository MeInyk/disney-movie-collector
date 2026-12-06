require "./test/test_helper"
require "minitest/mock"
require "faker"

class FakeDataGeneratorTest < Minitest::Test
  def test_string_and_symbol_fields_are_populated_and_support_dynamic_attributes
    [%w[title release_date directors url], %i[title release_date directors url]].each do |fields|
      collection = WebDataCollector::FakeDataGenerator.new(fields).generate(3)

      assert_instance_of WebDataCollector::ItemCollection, collection
      assert_equal 3, collection.size
      collection.each do |item|
        assert_equal fields.map(&:to_sym), item.to_h.keys
        refute_empty item.title
        refute_empty item.release_date
        refute_empty item.directors
        assert_match(%r{\Ahttps://example\.com/movies/\d+\z}, item.url)
      end
    end
  end

  def test_invalid_counts_are_rejected
    generator = WebDataCollector::FakeDataGenerator.new(%w[title url])
    [-1, 1.5, "2", nil, true].each do |count|
      assert_raises(ArgumentError) { generator.generate(count) }
    end
  end

  def test_zero_records_does_not_generate_values
    Faker::Book.stub(:title, -> { flunk "No fake data should be requested" }) do
      assert WebDataCollector::FakeDataGenerator.new(%w[title url]).generate(0).empty?
    end
  end

  def test_default_count_and_repeated_batches_have_distinct_urls
    generator = WebDataCollector::FakeDataGenerator.new(%w[title url])
    first = generator.generate
    second = generator.generate(2)

    assert_equal 10, first.size
    assert_equal 12, (first.map(&:url) + second.map(&:url)).uniq.size
  end

  def test_fields_are_copied_and_custom_attributes_remain_available
    fields = %w[title url custom_note]
    generator = WebDataCollector::FakeDataGenerator.new(fields)
    fields.clear
    item = generator.generate(1).first

    refute_empty item.title
    assert_nil item.custom_note
    item.custom_note = "Test note"
    assert_equal "Test note", item[:custom_note]
  end

  def test_invalid_field_names_are_rejected_even_for_empty_batches
    [nil, "title", [:to_h], ["title", :title]].each do |fields|
      assert_raises(ArgumentError) { WebDataCollector::FakeDataGenerator.new(fields).generate(0) }
    end
  end
end
