require "mechanize"
require "nokogiri"
require "uri"

module WebDataCollector
  class SimpleWebsiteParser
    class StructureError < StandardError; end
    class FieldError < StandardError; end

    def initialize(config, logger = nil)
      @config = config
      @logger = logger
      @source = config[:source]
    end

    def parse
      @diagnostics = { rows: 0, header_rows: 0, data_rows: 0, parsed: 0, skipped: 0,
                       warnings: 0, field_warnings: {} }
      @logger&.debug("Parser configuration: table_selector=#{@source['table_selector'].inspect}, " \
                      "table_index=#{@source['table_index']}, row_selector=#{@source['row_selector'].inspect}")
      agent = Mechanize.new
      agent.user_agent = @source["user_agent"]
      agent.open_timeout = @source["timeout"]
      agent.read_timeout = @source["timeout"]

      page = agent.get(@source["url"])
      unless page.respond_to?(:search) && page.respond_to?(:uri)
        raise StructureError, "The source did not return an HTML page. Check source.url and the server response."
      end

      tables = page.search(@source["table_selector"])
      table = tables[@source["table_index"]]

      unless table
        raise StructureError, "Required table not found. Check source.table_selector and source.table_index (matched #{tables.size} tables)."
      end

      rows = normalize_rows(table)
      @diagnostics[:rows] = rows.size
      if rows.empty?
        raise StructureError, "No rows matched source.row_selector. The table may be empty or its structure may have changed."
      end

      collection = ItemCollection.new
      fields = @source["fields"]

      rows.each do |entry|
        if entry[:header]
          @diagnostics[:header_rows] += 1
          next
        end
        @diagnostics[:data_rows] += 1
        row = entry[:node]
        attributes = {}

        fields.each do |name, options|
          begin
            attributes[name] = extract_value(row.at_css(options["selector"]), options, page.uri)
          rescue FieldError => e
            attributes[name] = nil
            @diagnostics[:warnings] += 1
            @diagnostics[:field_warnings][name] = @diagnostics[:field_warnings].fetch(name, 0) + 1
            @logger&.warn("Row #{entry[:number]}, field #{name}: #{e.message} (selector: #{options['selector']})")
          end
        end

        missing = %w[title url].select { |name| attributes[name].nil? }
        unless missing.empty?
          @diagnostics[:skipped] += 1
          @logger&.warn("Skipped row #{entry[:number]}: required fields unavailable: #{missing.join(', ')}")
          next
        end

        collection.add(Item.new(fields.keys, attributes))
        @diagnostics[:parsed] += 1
      end

      @diagnostics[:field_warnings].each do |name, count|
        if count == @diagnostics[:data_rows]
          @logger&.warn("Field #{name} could not be extracted from any data row. Check its selector and the page structure.")
        end
      end
      if collection.empty?
        raise StructureError, "No valid records were found. The source may be empty or its structure may have changed; check the title and URL selectors."
      end
      @logger&.info("Parsed records: #{collection.size}")

      collection
    rescue StandardError => e
      @logger&.error("Parsing error: #{e.message}")
      @logger&.debug("#{e.class}: #{e.backtrace&.join("\n")}")
      raise
    ensure
      if @diagnostics
        @logger&.info("Parser summary: rows=#{@diagnostics[:rows]}, headers=#{@diagnostics[:header_rows]}, " \
                      "data_rows=#{@diagnostics[:data_rows]}, parsed=#{@diagnostics[:parsed]}, " \
                      "skipped=#{@diagnostics[:skipped]}, field_warnings=#{@diagnostics[:warnings]}")
      end
    end

    def diagnostics
      return nil unless @diagnostics

      @diagnostics.merge(field_warnings: @diagnostics[:field_warnings].dup)
    end

    private

    def normalize_rows(table)
      pending = {}

      table.css(@source["row_selector"]).each_with_index.map do |row, index|
        cells = {}
        column = 0

        pending.keys.each do |index|
          cell, remaining = pending[index]
          cells[index] = cell.dup

          if remaining <= 1
            pending.delete(index)
          else
            pending[index] = [cell, remaining - 1]
          end
        end

        row.xpath("./th | ./td").each do |cell|
          column += 1 while cells.key?(column)

          rowspan = [cell["rowspan"].to_i, 1].max
          colspan = [cell["colspan"].to_i, 1].max

          colspan.times do
            column += 1 while cells.key?(column)

            copy = cell.dup
            copy.remove_attribute("rowspan")
            copy.remove_attribute("colspan")

            cells[column] = copy

            if rowspan > 1
              pending[column] = [copy, rowspan - 1]
            end

            column += 1
          end
        end

        normalized = Nokogiri::XML::Node.new("tr", row.document)

        cells.sort_by { |index, _cell| index }.each do |_, cell|
          normalized.add_child(cell)
        end

        original_cells = row.xpath("./th | ./td")
        header = row.ancestors.any? { |ancestor| ancestor.name == "thead" } ||
                 (!original_cells.empty? && original_cells.all? { |cell| cell.name == "th" } && row.css("a").empty?)
        { node: normalized, number: index + 1, header: header }
      end
    end

    def extract_value(element, options, base_url)
      raise FieldError, "element not found" unless element

      if options["attribute"]
        value = element[options["attribute"]]
        raise FieldError, "HTML attribute #{options['attribute']} is missing" if value.nil?
      else
        copy = element.dup
        copy.css("sup.reference, .sr-only").remove
        copy.css("br").each { |br| br.replace(" ") }

        value = copy.text.gsub(/\s+/, " ").strip
      end

      value = value.to_s.strip
      raise FieldError, "value is empty" if value.empty?

      case options["type"]
      when "url"
        url = URI.join(base_url.to_s, value)
        unless url.is_a?(URI::HTTP) && url.host && !url.host.empty? && (1..65_535).cover?(url.port)
          raise FieldError, "URL must use HTTP or HTTPS and contain a valid host and port"
        end
        url.to_s
      when "integer"
        Integer(value, 10)
      when "float"
        number = Float(value)
        raise FieldError, "number must be finite" unless number.finite?
        number
      else
        value
      end
    rescue ArgumentError, URI::InvalidURIError, URI::InvalidComponentError
      raise FieldError, "invalid #{options['type']} value"
    end
  end
end
