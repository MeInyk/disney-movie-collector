require "./test/test_helper"

class ItemTest < Minitest::Test
  def setup
    @fields = %w[title release_date url]

    @item = WebDataCollector::Item.new(
      @fields,
      {
        title: "Frozen",
        release_date: "November 27, 2013"
      }
    )
  end

  def test_dynamic_getter
    assert_equal "Frozen", @item.title
  end

  def test_dynamic_setter
    @item.title = "Moana"

    assert_equal "Moana", @item.title
  end

  def test_attribute_access
    assert_equal "Frozen", @item[:title]
  end

  def test_attribute_assignment
    @item[:title] = "Encanto"

    assert_equal "Encanto", @item.title
  end

  def test_unknown_attribute
    assert_raises(ArgumentError) do
      @item[:rating] = 10
    end
  end

  def test_empty_attribute
    assert_nil @item.url
  end

  def test_to_hash
    expected = {
      title: "Frozen",
      release_date: "November 27, 2013",
      url: nil
    }

    assert_equal expected, @item.to_h
  end

  def test_equality_compares_values_independently_of_field_declaration_order
    copy = WebDataCollector::Item.new(@fields.reverse, @item.to_h)

    assert_equal @item, copy
    assert @item.eql?(copy)
    assert_equal @item.hash, copy.hash
    refute_equal @item, @item.to_h
    refute_equal @item, nil

    copy.title = "Moana"
    refute_equal @item, copy
    refute @item.eql?(copy)
  end

  def test_equal_items_can_be_used_in_hashes_and_deduplicated
    copy = WebDataCollector::Item.new(@fields, @item.to_h)

    assert_equal "stored", { @item => "stored" }[copy]
    assert_equal 1, [@item, copy].uniq.size
  end

  def test_equality_distinguishes_missing_fields_and_preserves_ruby_numeric_semantics
    integer = WebDataCollector::Item.new(%w[rating], rating: 2)
    decimal = WebDataCollector::Item.new(%w[rating], rating: 2.0)
    extra_field = WebDataCollector::Item.new(%w[rating url], rating: 2)

    assert_equal integer, decimal
    refute integer.eql?(decimal)
    refute_equal integer, extra_field
  end

  def test_comparison_by_a_dynamic_field_uses_its_original_type
    two = WebDataCollector::Item.new(%w[price], price: 2)
    ten = WebDataCollector::Item.new(%w[price], price: 10.5)
    same = WebDataCollector::Item.new(%w[price], price: 2.0)

    assert_equal(-1, two.compare_by(ten, :price))
    assert_equal 1, ten.compare_by(two, "price")
    assert_equal 0, two.compare_by(same, :price)
  end

  def test_comparison_by_a_field_handles_missing_values_explicitly
    missing = WebDataCollector::Item.new(@fields)

    assert_equal 1, missing.compare_by(@item, :title)
    assert_equal(-1, @item.compare_by(missing, :title))
    assert_equal(-1, missing.compare_by(@item, :title, nils: :first))
    assert_equal 0, missing.compare_by(@item, :url)
  end

  def test_invalid_comparisons_fail_with_clear_errors
    incompatible = WebDataCollector::Item.new(@fields, title: 10)

    assert_raises(ArgumentError) { @item.compare_by("Frozen", :title) }
    assert_raises(ArgumentError) { @item.compare_by(incompatible, :title) }
    assert_raises(KeyError) { @item.compare_by(@item, :unknown) }
    assert_raises(ArgumentError) { @item.compare_by(@item, :title, nils: :middle) }
    assert_raises(ArgumentError) { @item.compare_by(@item, nil) }
  end
end
