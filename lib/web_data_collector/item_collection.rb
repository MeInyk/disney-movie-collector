module WebDataCollector
  class ItemCollection
    include Enumerable

    def initialize
      @items = []
    end

    def add(item)
      unless item.is_a?(Item)
        raise ArgumentError, "Only Item objects are allowed"
      end

      @items << item
      self
    end

    def each(&block)
      return enum_for(:each) unless block

      @items.each(&block)
    end

    def size
      @items.size
    end

    def empty?
      @items.empty?
    end

    def remove(item)
      @items.delete(item)
    end

    def search(field, value)
      @items.find do |item|
        item[field] == value
      end
    end

    def filter(&block)
      raise ArgumentError, "Filter requires a block" unless block
      result = self.class.new

      @items.select(&block).each do |item|
        result.add(item)
      end

      result
    end

    def sort_by_field(field, direction: :asc, nils: :last)
      unless (field.is_a?(String) || field.is_a?(Symbol)) && !field.to_s.empty?
        raise ArgumentError, "Sort field must be a non-empty string or symbol"
      end
      raise ArgumentError, "direction must be :asc or :desc" unless %i[asc desc].include?(direction)
      raise ArgumentError, "nils must be :first or :last" unless %i[first last].include?(nils)

      # Check the field even when there are too few records to invoke a comparator.
      @items.each { |item| item[field] }
      result = self.class.new

      @items.each_with_index.sort do |(left, left_index), (right, right_index)|
        comparison = left.compare_by(right, field, nils: nils)
        if direction == :desc && !left[field].nil? && !right[field].nil?
          comparison = -comparison
        end
        comparison.zero? ? left_index <=> right_index : comparison
      end.each do |item, _index|
        result.add(item)
      end

      result
    end

    def to_a
      @items.map(&:to_h)
    end
  end
end
