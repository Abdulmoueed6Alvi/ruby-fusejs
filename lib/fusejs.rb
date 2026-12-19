# frozen_string_literal: true

require_relative "fusejs/version"
require_relative "fusejs/util"
require_relative "fusejs/diacritics"
require_relative "fusejs/config"
require_relative "fusejs/key_store"
require_relative "fusejs/get"
require_relative "fusejs/fuse_index"
require_relative "fusejs/bitap"
require_relative "fusejs/extended_search"
require_relative "fusejs/token_search"
require_relative "fusejs/fuse"

# Fuzzy search for Ruby, a port of Fuse.js.
#
#   fuse = FuseJS.new(["Old Man's War", "The Lock Artist", "HTML5"], include_score: true)
#   fuse.search("od man")  # => [{ item: "Old Man's War", ref_index: 0, score: ... }]
module FuseJS
  class << self
    # Shorthand for FuseJS::Fuse.new.
    def new(docs, options = {}, index = nil)
      Fuse.new(docs, options, index)
    end

    # Build an index ahead of time (to reuse it, or to save it for Fuse.parseIndex in JavaScript).
    def create_index(keys, docs, get_fn: nil, field_norm_weight: 1)
      index = FuseIndex.new(get_fn: get_fn || Get.method(:call), field_norm_weight: field_norm_weight)
      index.set_keys(keys.map { |key| KeyStore.create_key(key) })
      index.set_sources(docs)
      index.create
      index
    end

    # Load an index saved with FuseIndex#to_json, or by JSON.stringify(fuse.getIndex()) in JavaScript.
    # +data+ is the JSON string or the parsed hash.
    def parse_index(data, get_fn: nil, field_norm_weight: 1)
      data = JSON.parse(data) if data.is_a?(String)
      data = data.transform_keys(&:to_s)
      index = FuseIndex.new(get_fn: get_fn || Get.method(:call), field_norm_weight: field_norm_weight)
      keys = data["keys"].map do |key|
        key = key.transform_keys(&:to_s)
        Key.new(key["path"], key["id"], key["weight"], key["src"], nil)
      end
      index.set_keys(keys)
      index.set_index_records(data["records"].map { |record| FuseIndex.record_from_h(record) })
      index
    end

    # Fuzzy-match one pattern against one text, without a list.
    # @return [Hash] { is_match:, score:, indices: (with include_matches) }
    def match(pattern, text, options = {})
      options = Config.merged(options)
      if options[:use_token_search]
        raise ArgumentError, "FuseJS.match does not support use_token_search: token search needs a whole collection"
      end

      Fuse.create_searcher(pattern, options).search_in(text)
    end

    # The default options.
    def config
      Config::DEFAULTS
    end
  end
end
