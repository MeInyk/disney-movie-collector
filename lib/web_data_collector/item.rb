module WebDataCollector
  class Item
    def initialize(fields, attributes = {})
      unless fields.respond_to?(:map) && attributes.is_a?(Hash)
        raise ArgumentError, "Item requires a collection of field names and an attributes mapping"
      end
      names = fields.map { |field| SettingChecks.field_name!(field) }
      raise ArgumentError, "Duplicate Item field" unless names.uniq.size == names.size
      @attributes = {}

      names.each do |field|
        name = field.to_sym

        @attributes[name] = nil

        define_singleton_method(name) do
          @attributes[name]
        end

        define_singleton_method("#{name}=") do |value|
          @attributes[name] = value
        end
      end

      attributes.each do |name, value|
        self[name] = value
      end
    end

    def [](name)
      @attributes.fetch(name.to_sym)
    end

    def []=(name, value)
      key = name.to_sym

      unless @attributes.key?(key)
        raise ArgumentError, "Unknown attribute: #{name}"
      end

      @attributes[key] = value
    end

    def to_h
      @attributes.dup
    end

    def ==(other)
      other.is_a?(Item) && @attributes == other.to_h
    end

    def eql?(other)
      other.is_a?(Item) && @attributes.eql?(other.to_h)
    end

    def hash
      @attributes.hash
    end

    def compare_by(other, field, nils: :last)
      raise ArgumentError, "Can only compare Item objects" unless other.is_a?(Item)
      unless (field.is_a?(String) || field.is_a?(Symbol)) && !field.to_s.empty?
        raise ArgumentError, "Comparison field must be a non-empty string or symbol"
      end
      raise ArgumentError, "nils must be :first or :last" unless %i[first last].include?(nils)

      left = self[field]
      right = other[field]
      if left.nil? || right.nil?
        return 0 if left.nil? && right.nil?

        nil_order = nils == :first ? -1 : 1
        return left.nil? ? nil_order : -nil_order
      end

      comparison = left <=> right
      if comparison.nil?
        raise ArgumentError, "Incomparable values for field #{field}: #{left.class} and #{right.class}"
      end
      comparison
    end

    def inspect
      "#<#{self.class.name} #{@attributes.inspect}>"
    end
  end
end
