require "./test/test_helper"
require "date"

class ItemCollectionTest < Minitest::Test
  def setup
    @fields = %w[title release_date url]
    @collection = WebDataCollector::ItemCollection.new

    @frozen = WebDataCollector::Item.new(
      @fields,
      { title: "Frozen", release_date: "2013" }
    )

    @moana = WebDataCollector::Item.new(
      @fields,
      { title: "Moana", release_date: "2016" }
    )

    @encanto = WebDataCollector::Item.new(
      @fields,
      { title: "Encanto", release_date: "2021" }
    )

    @collection.add(@frozen)
    @collection.add(@moana)
    @collection.add(@encanto)
  end

  def test_size
    assert_equal 3, @collection.size
  end

  def test_add_item
    item = WebDataCollector::Item.new(
      @fields, { title: "Bambi" }
    )

    @collection.add(item)

    assert_equal 4, @collection.size
  end

  def test_search
    result = @collection.search(:title, "Frozen")

    assert_equal @frozen, result
  end

  def test_filter
    result = @collection.filter do |item|
      item.release_date.to_i >= 2016
    end

    assert_equal 2, result.size
  end

  def test_sort
    result = @collection.sort_by_field(:title)

    assert_equal(
      ["Encanto", "Frozen", "Moana"],
      result.map(&:title)
    )
  end

  def test_iteration
    titles = @collection.map(&:title)

    assert_equal ["Frozen", "Moana", "Encanto"], titles
  end

  def test_empty_collection
    collection = WebDataCollector::ItemCollection.new

    assert_equal 0, collection.size
  end

  def test_to_array
    assert_equal(
      [@frozen.to_h, @moana.to_h, @encanto.to_h],
      @collection.to_a
    )
  end

  def test_sorting_numbers_uses_numeric_order_and_keeps_the_original_collection
    collection = collection_with_values([10, 2, 3.5, -1, 0])
    sorted = collection.sort_by_field(:value)

    assert_instance_of WebDataCollector::ItemCollection, sorted
    assert_equal [-1, 0, 2, 3.5, 10], sorted.map(&:value)
    assert_equal [10, 2, 3.5, -1, 0], collection.map(&:value)
    assert_same collection.first, sorted.map { |item| item }.last
  end

  def test_descending_sort_keeps_nil_last_by_default
    collection = collection_with_values([nil, 10, 2, nil, 3.5])

    assert_equal [10, 3.5, 2, nil, nil], collection.sort_by_field(:value, direction: :desc).map(&:value)
    assert_equal [2, 3.5, 10, nil, nil], collection.sort_by_field(:value).map(&:value)
    assert_equal [nil, nil, 10, 3.5, 2], collection.sort_by_field(:value, direction: :desc, nils: :first).map(&:value)
    assert_equal [nil, nil, 2, 3.5, 10], collection.sort_by_field("value", nils: :first).map(&:value)
  end

  def test_equal_values_keep_insertion_order_in_both_directions
    collection = collection_with_values([2, nil, 10, 2.0, nil])

    assert_equal [0, 3, 2, 1, 4], collection.sort_by_field(:value).map(&:position)
    assert_equal [2, 0, 3, 1, 4], collection.sort_by_field(:value, direction: :desc).map(&:position)
  end

  def test_strings_keep_text_order_without_implicit_numeric_conversion
    collection = collection_with_values(["2", "10", "", "Мавка", nil])

    assert_equal ["", "10", "2", "Мавка", nil], collection.sort_by_field(:value).map(&:value)
    assert_equal ["Мавка", "2", "10", "", nil], collection.sort_by_field(:value, direction: :desc).map(&:value)
  end

  def test_date_values_use_calendar_order
    early = Date.new(2023, 1, 2)
    late = Date.new(2024, 1, 1)
    collection = collection_with_values([late, nil, early])

    assert_equal [early, late, nil], collection.sort_by_field(:value).map(&:value)
  end

  def test_incompatible_values_and_unknown_fields_are_reported
    incompatible = collection_with_values([10, "2"])
    assert_raises(ArgumentError) { incompatible.sort_by_field(:value) }
    assert_equal [10, "2"], incompatible.map(&:value)

    single = collection_with_values([1])
    assert_raises(KeyError) { single.sort_by_field(:unknown) }
    assert_raises(ArgumentError) { single.sort_by_field(nil) }
    assert_raises(ArgumentError) { single.sort_by_field(:value, direction: :sideways) }
    assert_raises(ArgumentError) { single.sort_by_field(:value, nils: :middle) }
  end

  def test_empty_and_single_item_collections_can_be_sorted
    empty = WebDataCollector::ItemCollection.new
    assert empty.sort_by_field(:value).empty?
    assert_raises(ArgumentError) { empty.sort_by_field(:value, direction: :sideways) }
    assert_raises(ArgumentError) { empty.sort_by_field(:value, nils: :middle) }
    assert_equal [nil], collection_with_values([nil]).sort_by_field(:value).map(&:value)
  end

  def test_value_equality_works_with_search_membership_and_removal
    copy = WebDataCollector::Item.new(@fields, @frozen.to_h)

    assert @collection.include?(copy)
    assert_equal @frozen, @collection.search(:title, "Frozen")
    assert_equal @frozen, @collection.remove(copy)
    assert_equal ["Moana", "Encanto"], @collection.map(&:title)
  end

  def test_invalid_objects_and_missing_filter_blocks_are_rejected
    [nil, {}, "movie"].each { |value| assert_raises(ArgumentError) { @collection.add(value) } }
    assert_raises(ArgumentError) { @collection.filter }
    assert_equal 3, @collection.size
  end

  def test_empty_filter_result_does_not_change_the_original_collection
    result = @collection.filter { false }
    assert_instance_of WebDataCollector::ItemCollection, result
    assert result.empty?
    assert_equal 3, @collection.size
  end

  def test_enumerator_and_enumerable_operations_return_item_objects
    iterator = @collection.each
    assert_instance_of Enumerator, iterator
    assert_same @frozen, iterator.next
    assert_equal [@frozen, @moana, @encanto], @collection.each.to_a
    assert_same @encanto, @collection.max_by { |item| item.release_date.to_i }
    assert_equal ["Frozen", "Moana"], @collection.select { |item| item.release_date.to_i < 2020 }.map(&:title)
  end

  def test_missing_search_and_removal_leave_the_collection_unchanged
    assert_nil @collection.search(:title, "Missing")
    assert_nil @collection.remove(WebDataCollector::Item.new(@fields, title: "Missing"))
    assert_equal 3, @collection.size
    @collection.add(WebDataCollector::Item.new(@fields, @frozen.to_h))
    @collection.remove(@frozen)
    assert_equal ["Moana", "Encanto"], @collection.map(&:title)
  end

  private

  def collection_with_values(values)
    WebDataCollector::ItemCollection.new.tap do |collection|
      values.each_with_index do |value, index|
        collection.add(WebDataCollector::Item.new(%w[value position], value: value, position: index))
      end
    end
  end
end
