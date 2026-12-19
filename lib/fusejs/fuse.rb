# frozen_string_literal: true

module FuseJS
  # Fuzzy search over a list of strings or of hashes/objects, ported from Fuse.js.
  #
  #   books = [{ "title" => "Old Man's War", "author" => { "name" => "John Scalzi" } }, ...]
  #   fuse = FuseJS::Fuse.new(books, keys: ["title", "author.name"], include_score: true)
  #   fuse.search("jon")  # => [{ item: {...}, ref_index: 0, score: 0.25 }, ...]
  class Fuse
    AND = "$and"
    OR = "$or"
    PATH = "$path"
    PATTERN = "$val"

    @searchers = []

    class << self
      # Search strategies tried before plain Bitap (extended search, token search, plugins).
      attr_reader :searchers

      # Add a search strategy: a class with self.condition(pattern, options) and #search_in(text).
      def use(*plugins)
        @searchers.concat(plugins)
      end

      # @api private
      def create_searcher(pattern, options)
        klass = @searchers.find { |searcher| searcher.condition(pattern, options) }
        klass ? klass.new(pattern, options) : BitapSearch.new(pattern, options)
      end
    end

    attr_reader :options

    # @param docs [Array<String, Hash, Object>] the list to search
    # @param options [Hash] Fuse.js options, in snake_case (or Fuse.js's camelCase)
    # @param index [FuseIndex, nil] an index made ahead with FuseJS.create_index or FuseJS.parse_index
    def initialize(docs, options = {}, index = nil)
      @options = Config.merged(options)
      @options[:get_fn] ||= Get.method(:call)
      @key_store = KeyStore.new(@options[:keys])
      @inverted_index = nil
      set_collection(docs, index)
    end

    # Replace the list (and optionally its prepared index).
    def set_collection(docs, index = nil)
      @docs = docs
      raise ArgumentError, "Incorrect 'index' type" if index && !index.is_a?(FuseIndex)

      @my_index = index || FuseJS.create_index(@options[:keys], @docs, get_fn: @options[:get_fn],
                                                                        field_norm_weight: @options[:field_norm_weight])
      if @options[:use_token_search]
        @inverted_index = InvertedIndex.build(@my_index.records, @my_index.keys.length, analyzer)
      end
      invalidate_searcher
    end

    # Add a document to the end of the list.
    def add(doc)
      return if doc.nil?

      @docs << doc
      record = @my_index.add(doc, @docs.length - 1)
      @inverted_index.ingest(record, @my_index.keys.length, analyzer) if @inverted_index && record
      invalidate_searcher
    end

    # Remove the documents the block (or +predicate+) selects. Returns them.
    def remove(predicate = nil, &block)
      predicate ||= block || ->(_doc, _idx) { false }
      results = []
      removed = []
      @docs.each_with_index do |doc, i|
        next unless call_predicate(predicate, doc, i)

        results << doc
        removed << i
      end
      unless removed.empty?
        @inverted_index&.remove_and_shift(removed)
        @docs = @docs.reject.with_index { |_, i| removed.include?(i) }
        @my_index.remove_all(removed)
        invalidate_searcher
      end
      results
    end

    # Remove the document at +idx+ and return it.
    def remove_at(idx)
      raise ArgumentError, INVALID_DOC_INDEX unless idx.is_a?(Integer) && idx >= 0 && idx < @docs.length

      @inverted_index&.remove_and_shift([idx])
      doc = @docs.delete_at(idx)
      @my_index.remove_at(idx)
      invalidate_searcher
      doc
    end

    # The index Fuse searches (save it with #to_json).
    def get_index # rubocop:disable Naming/AccessorMethodName
      @my_index
    end
    alias index get_index

    # Search the list.
    #
    # @param query [String, Hash] a pattern, or a logical query such as
    #   { "$and" => [{ "author" => "jon" }, { "title" => "old" }] }
    # @param limit [Integer, nil] return at most this many results
    # @return [Array<Hash>] results with :item and :ref_index, and :score and
    #   :matches when include_score / include_matches are on, best first
    def search(query, limit: nil)
      limit = -1 if limit.nil?
      opts = @options
      if query.is_a?(String) && query.strip.empty?
        docs = @docs.each_with_index.map { |item, idx| { item: item, ref_index: idx } }
        docs = docs.first(limit) if limit > -1
        return docs
      end

      results = if query.is_a?(String)
                  @docs[0].is_a?(String) ? search_string_list(query) : search_object_list(query)
                else
                  search_logical(query)
                end
      results.each { |r| r[:score] = Fuse.compute_score_single(r[:matches], opts[:ignore_field_norm]) }
      if opts[:should_sort]
        comparator = sort_comparator
        results = if query.is_a?(String)
                    results.sort { |a, b| nonzero(comparator.call(a, b)) || (a[:idx] <=> b[:idx]) }
                  else
                    results.each_with_index.sort { |(a, i), (b, j)| nonzero(comparator.call(a, b)) || (i <=> j) }.map(&:first)
                  end
      end
      results = results.first(limit) if limit > -1
      format(results)
    end

    # @api private
    def self.compute_score_single(matches, ignore_field_norm)
      total = 1.0
      matches.each do |match|
        weight = match[:key]&.weight
        score = match[:score].zero? && weight ? Float::EPSILON : match[:score]
        total *= score**((weight || 1) * (ignore_field_norm ? 1 : match[:norm]))
      end
      total
    end

    private

    def nonzero(value)
      value.zero? ? nil : value
    end

    def call_predicate(predicate, doc, idx)
      predicate.arity == 1 ? predicate.call(doc) : predicate.call(doc, idx)
    end

    def analyzer
      Analyzer.new(is_case_sensitive: @options[:is_case_sensitive], ignore_diacritics: @options[:ignore_diacritics],
                   tokenize: @options[:tokenize])
    end

    def invalidate_searcher
      @last_query = nil
      @last_searcher = nil
    end

    def searcher_for(query)
      return @last_searcher if !@last_query.nil? && @last_query == query

      options = @inverted_index ? @options.merge(_inverted_index: @inverted_index) : @options
      @last_query = query
      @last_searcher = Fuse.create_searcher(query, options)
    end

    # The default sort: by score, then by position in the list. A custom
    # sort_fn gets two results ({ score:, idx:, item:, matches: }) and returns -1, 0 or 1.
    def sort_comparator
      return @options[:sort_fn] if @options[:sort_fn]

      lambda do |a, b|
        if a[:score] == b[:score]
          a[:idx] < b[:idx] ? -1 : 1
        else
          a[:score] < b[:score] ? -1 : 1
        end
      end
    end

    def require_all_tokens?
      @options[:use_token_search] && @options[:token_match].to_s == "all"
    end

    def search_string_list(query)
      searcher = searcher_for(query)
      results = []
      @my_index.records.each do |record|
        text = record[:v]
        next if text.nil?

        res = searcher.search_in(text)
        next unless res[:is_match]

        match = { score: res[:score], value: text, norm: record[:n], indices: res[:indices] }
        copy_token_fields(match, res) if require_all_tokens?
        matches = [match]
        next if require_all_tokens? && !covers_all_tokens?(matches)

        results << { item: text, idx: record[:i], matches: matches }
      end
      results
    end

    def search_object_list(query)
      searcher = searcher_for(query)
      keys = normalized_keys
      results = []
      @my_index.records.each do |record|
        item = record[:fields]
        next if item.nil?

        matches = []
        any_key_failed = false
        has_inverse = false
        keys.each_with_index do |key, key_index|
          key_matches = find_matches(key, item[key_index], searcher)
          if key_matches.empty?
            any_key_failed = true
          else
            matches.concat(key_matches)
            has_inverse = true if key_matches[0][:has_inverse]
          end
        end
        next if has_inverse && any_key_failed
        next if matches.empty? || (require_all_tokens? && !covers_all_tokens?(matches))

        results << { idx: record[:i], item: item, matches: matches }
      end
      results
    end

    def search_logical(query)
      expression = QueryParser.parse(query, @options)
      keys = normalized_keys
      evaluate = lambda do |node, item, idx|
        unless node.key?(:children)
          matches = if node[:key_id].nil?
                      keys.each_with_index.flat_map { |key, key_index| find_matches(key, item[key_index], node[:searcher]) }
                    else
                      find_matches(@key_store.get(node[:key_id]),
                                   @my_index.value_for_item_at_key_id(item, node[:key_id]), node[:searcher])
                    end
          next matches.empty? ? [] : [{ idx: idx, item: item, matches: matches }]
        end
        res = []
        node[:children].each do |child|
          result = evaluate.call(child, item, idx)
          if !result.empty?
            res.concat(result)
          elsif node[:operator] == AND
            res = []
            break
          end
        end
        res
      end

      result_map = {}
      results = []
      @my_index.records.each do |record|
        item = record[:fields]
        next if item.nil?

        exp_results = evaluate.call(expression, item, record[:i])
        next if exp_results.empty?

        unless result_map.key?(record[:i])
          result_map[record[:i]] = { idx: record[:i], item: item, matches: [] }
          results << result_map[record[:i]]
        end
        exp_results.each { |r| result_map[record[:i]][:matches].concat(r[:matches]) }
      end
      results
    end

    def normalized_keys
      @my_index.keys.map { |key| @key_store.get(key.id) || key }
    end

    def find_matches(key, value, searcher)
      return [] if value.nil?

      values = value.is_a?(Array) ? value : [value]
      values.filter_map do |sub|
        text = sub[:v]
        next if text.nil?

        res = searcher.search_in(text)
        next unless res[:is_match]

        match = { score: res[:score], key: key, value: text, norm: sub[:n], indices: res[:indices],
                  has_inverse: res[:has_inverse] }
        match[:idx] = sub[:i] if value.is_a?(Array)
        copy_token_fields(match, res) unless res[:term_count].nil?
        match
      end
    end

    def copy_token_fields(match, res)
      match[:matched_mask] = res[:matched_mask]
      match[:matched_terms] = res[:matched_terms]
      match[:term_count] = res[:term_count]
    end

    def covers_all_tokens?(matches)
      term_count = matches.empty? ? nil : matches[0][:term_count]
      return true if term_count.nil?

      if term_count <= TokenSearch::MAX_MASK_TERMS
        coverage = matches.reduce(0) { |acc, m| acc | (m[:matched_mask] || 0) }
        return coverage == (2**term_count) - 1
      end
      matches.flat_map { |m| m[:matched_terms] || [] }.uniq.length == term_count
    end

    def format(results)
      results.map do |result|
        idx = result[:idx]
        data = { item: @docs[idx], ref_index: idx }
        data[:matches] = format_matches(result) if @options[:include_matches]
        data[:score] = result[:score] if @options[:include_score]
        data
      end
    end

    def format_matches(result)
      result[:matches].filter_map do |match|
        next if match[:indices].nil? || match[:indices].empty?

        obj = { indices: match[:indices], value: match[:value] }
        obj[:key] = match[:key].id if match[:key]
        obj[:ref_index] = match[:idx] if match[:idx] && match[:idx] > -1
        obj
      end
    end
  end

  # @api private
  # Parses logical queries ({ "$and" => [...] }, { "$or" => [...] }, { key => pattern }).
  module QueryParser
    module_function

    def expression?(query)
      query.is_a?(Hash) && (truthy?(query[Fuse::AND]) || truthy?(query[Fuse::OR]))
    end

    def truthy?(value)
      !value.nil? && value != false
    end

    def parse(query, options, auto: true)
      query = stringify_keys(query)
      query = { Fuse::AND => query.keys.map { |k| { k => query[k] } } } unless expression?(query)
      next_node(query, options, auto)
    end

    def stringify_keys(query)
      case query
      when Hash then query.to_h { |k, v| [k.to_s, stringify_keys(v)] }
      when Array then query.map { |v| stringify_keys(v) }
      else query
      end
    end

    def next_node(query, options, auto)
      if query.is_a?(String)
        node = { key_id: nil, pattern: query }
        node[:searcher] = Fuse.create_searcher(query, options) if auto
        return node
      end
      keys = query.keys
      path_query = truthy?(query[Fuse::PATH])
      if !path_query && keys.length > 1 && !expression?(query)
        return next_node({ Fuse::AND => keys.map { |k| { k => query[k] } } }, options, auto)
      end

      if !expression?(query) # a leaf
        key = path_query ? query[Fuse::PATH] : keys[0]
        pattern = path_query ? query[Fuse::PATTERN] : query[key]
        raise ArgumentError, "Invalid value for key #{key}" unless pattern.is_a?(String)

        node = { key_id: KeyStore.key_id(key), pattern: pattern }
        node[:searcher] = Fuse.create_searcher(pattern, options) if auto
        return node
      end

      node = { children: [], operator: keys[0] }
      keys.each do |key|
        value = query[key]
        value.each { |item| node[:children] << next_node(item, options, auto) } if value.is_a?(Array)
      end
      node
    end
  end

  Fuse.use(ExtendedSearch, TokenSearch)
end
