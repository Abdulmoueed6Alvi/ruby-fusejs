# frozen_string_literal: true

require "json"

module FuseJS
  # @api private
  # Fuse.js's field-length norm: 1 / sqrt(number of words), rounded to 3 decimals.
  class Norm
    def initialize(weight = 1, mantissa = 3)
      @weight = weight
      @m = 10**mantissa
      @cache = {}
    end

    def get(value)
      tokens = 0
      in_word = false
      Util.units(value).each do |code|
        if separator?(code)
          in_word = false
        elsif !in_word
          tokens += 1
          in_word = true
        end
      end
      tokens = 1 if tokens.zero?
      @cache[tokens] ||= Util.js_round(@m / (tokens**(0.5 * @weight))) / @m.to_f
    end

    def clear
      @cache.clear
    end

    private

    def separator?(code)
      (code >= 9 && code <= 13) || code == 32 || code == 160
    end
  end

  # The search index: every document's searchable text, read once. Build one
  # ahead with FuseJS.create_index and pass it to Fuse.new, or save it with
  # #to_json and load it in JavaScript with Fuse.parseIndex (and back with
  # FuseJS.parse_index).
  class FuseIndex
    attr_reader :keys, :records, :docs

    def initialize(get_fn: Get.method(:call), field_norm_weight: 1)
      @norm = Norm.new(field_norm_weight, 3)
      @get_fn = get_fn
      @created = false
      @docs = []
      @keys = []
      @keys_map = {}
      @records = []
    end

    def set_sources(docs = [])
      @docs = docs
    end

    def set_index_records(records = [])
      @records = records
    end

    def set_keys(keys = [])
      @keys = keys
      @keys_map = {}
      keys.each_with_index { |key, idx| @keys_map[key.id] = idx }
    end

    def create
      return if @created || @docs.empty?

      @created = true
      @records = []
      if @docs[0].is_a?(String)
        @docs.each_with_index do |doc, i|
          record = string_record(doc, i)
          @records << record if record
        end
      else
        @docs.each_with_index { |doc, i| @records << object_record(doc, i) }
      end
      @norm.clear
    end

    def add(doc, doc_index)
      raise ArgumentError, INVALID_DOC_INDEX unless doc_index.is_a?(Integer) && doc_index >= 0

      if doc.is_a?(String)
        record = string_record(doc, doc_index)
        @records << record if record
        return record
      end
      record = object_record(doc, doc_index)
      @records << record
      record
    end

    def remove_at(idx)
      raise ArgumentError, INVALID_DOC_INDEX unless idx.is_a?(Integer) && idx >= 0

      position = @records.index { |r| r[:i] == idx }
      @records.delete_at(position) if position
      @records.each { |r| r[:i] -= 1 if r[:i] > idx }
    end

    def remove_all(indices)
      to_remove = indices.select { |v| v.is_a?(Integer) && v >= 0 }.uniq
      return if to_remove.empty?

      @records = @records.reject { |r| to_remove.include?(r[:i]) }
      sorted = to_remove.sort
      @records.each { |record| record[:i] -= sorted.bsearch_index { |v| v >= record[:i] } || sorted.length }
    end

    def value_for_item_at_key_id(item, key_id)
      item[@keys_map[key_id]]
    end

    def size
      @records.length
    end

    # The index in Fuse.js's JSON layout ({ "keys" => [...], "records" => [...] }).
    def to_h
      { "keys" => @keys.map(&:to_h), "records" => @records.map { |r| FuseIndex.record_to_h(r) } }
    end

    # The index as JSON that Fuse.parseIndex reads in JavaScript.
    def to_json(*args)
      to_h.to_json(*args)
    end

    # @api private
    def self.record_to_h(record)
      out = {}
      out["v"] = record[:v] if record.key?(:v)
      out["i"] = record[:i] if record.key?(:i)
      out["n"] = Util.js_number(record[:n]) if record.key?(:n)
      if record.key?(:fields)
        out["$"] = record[:fields].sort.to_h do |key_index, value|
          [key_index.to_s, value.is_a?(Array) ? value.map { |sub| record_to_h(sub) } : record_to_h(value)]
        end
      end
      out
    end

    # @api private
    def self.record_from_h(data)
      data = data.transform_keys(&:to_s)
      record = {}
      record[:v] = data["v"] if data.key?("v")
      record[:i] = data["i"] if data.key?("i")
      record[:n] = data["n"] if data.key?("n")
      if data.key?("$")
        record[:fields] = data["$"].to_h do |key_index, value|
          [key_index.to_s.to_i, value.is_a?(Array) ? value.map { |sub| record_from_h(sub) } : record_from_h(value)]
        end
      end
      record
    end

    private

    def string_record(doc, doc_index)
      return nil if doc.nil? || Util.blank?(doc)

      { v: doc, i: doc_index, n: @norm.get(doc) }
    end

    def object_record(doc, doc_index)
      record = { i: doc_index, fields: {} }
      @keys.each_with_index do |key, key_index|
        value = key.get_fn ? key.get_fn.call(doc) : @get_fn.call(doc, key.path)
        next if value.nil?

        if value.is_a?(Array)
          subs = []
          value.each_with_index do |item, i|
            next if item.nil?

            if item.is_a?(String)
              subs << { v: item, i: i, n: @norm.get(item) } unless Util.blank?(item)
            elsif item.is_a?(Hash) && !item[:v].nil?
              text = Util.to_js_string(item[:v])
              subs << { v: text, i: item[:i], n: @norm.get(text) } unless Util.blank?(text)
            end
          end
          record[:fields][key_index] = subs
        elsif value.is_a?(String) && !Util.blank?(value)
          record[:fields][key_index] = { v: value, n: @norm.get(value) }
        end
      end
      record
    end
  end

  INVALID_DOC_INDEX = "Invalid doc index: must be a non-negative integer within the bounds of the docs array"
end
