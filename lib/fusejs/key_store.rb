# frozen_string_literal: true

module FuseJS
  # A search key: a path into each document, with a weight.
  Key = Struct.new(:path, :id, :weight, :src, :get_fn) do
    def to_h
      { "path" => path, "id" => id, "weight" => Util.js_number(weight), "src" => src }
    end
  end

  # @api private
  class KeyStore
    attr_reader :keys

    def initialize(keys)
      @keys = []
      @key_map = {}
      total = 0
      keys.each do |key|
        obj = KeyStore.create_key(key)
        @keys << obj
        @key_map[obj.id] = obj
        total += obj.weight
      end
      @keys.each { |key| key.weight = key.weight.to_f / total }
    end

    def get(key_id)
      @key_map[key_id]
    end

    # A key from "title", ["author", "name"] or { name: "title", weight: 2, get_fn: ->(doc) { ... } }.
    def self.create_key(key)
      case key
      when Key then key.dup
      when String, Symbol, Array
        Key.new(key_path(key), key_id(key), 1, key, nil)
      when Hash
        key = key.transform_keys(&:to_s)
        raise ArgumentError, "Missing name property in key" unless key.key?("name")

        name = key["name"]
        weight = key["weight"].nil? ? 1 : key["weight"]
        raise ArgumentError, "Property 'weight' in key '#{key_id(name)}' must be a positive integer" if weight <= 0

        Key.new(key_path(name), key_id(name), weight, name, key["get_fn"] || key["getFn"])
      else
        raise ArgumentError, "Invalid key: #{key.inspect}"
      end
    end

    def self.key_path(key)
      key.is_a?(Array) ? key.map(&:to_s) : key.to_s.split(".", -1)
    end

    def self.key_id(key)
      key.is_a?(Array) ? key.map(&:to_s).join(".") : key.to_s
    end
  end
end
