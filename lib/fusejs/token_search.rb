# frozen_string_literal: true

module FuseJS
  # @api private
  # Splits text into terms for token search.
  class Analyzer
    DEFAULT_TOKEN = /[\p{L}\p{M}\p{N}_]+/

    def initialize(is_case_sensitive: false, ignore_diacritics: false, tokenize: nil)
      @is_case_sensitive = is_case_sensitive
      @ignore_diacritics = ignore_diacritics
      @tokenize = case tokenize
                  when Proc, Method
                    validated = false
                    lambda do |text|
                      result = tokenize.call(text)
                      unless validated
                        validated = true
                        unless result.is_a?(Array) && result.all?(String)
                          raise ArgumentError, "[Fuse] tokenize function must return an array of strings"
                        end
                      end
                      result
                    end
                  when Regexp then ->(text) { text.to_enum(:scan, tokenize).map { Regexp.last_match(0) } }
                  else ->(text) { text.scan(DEFAULT_TOKEN) }
                  end
    end

    def tokenize(text)
      text = Util.lowercase(text) unless @is_case_sensitive
      text = Diacritics.strip(text) if @ignore_diacritics
      @tokenize.call(text)
    end
  end

  # @api private
  # Document frequencies of terms, for token search's IDF weights.
  class InvertedIndex
    attr_accessor :field_count, :df, :doc_field_count, :doc_term_field_hits

    def initialize
      @field_count = 0
      @df = {}
      @doc_field_count = {}
      @doc_term_field_hits = {}
    end

    def self.build(records, key_count, analyzer)
      index = new
      records.each { |record| index.ingest(record, key_count, analyzer) }
      index
    end

    def ingest(record, key_count, analyzer)
      if record.key?(:v)
        add_field(record[:v], record[:i], analyzer)
        return
      end
      fields = record[:fields]
      return unless fields

      key_count.times do |key_idx|
        value = fields[key_idx]
        next unless value

        if value.is_a?(Array)
          value.each { |sub| add_field(sub[:v], record[:i], analyzer) }
        else
          add_field(value[:v], record[:i], analyzer)
        end
      end
    end

    def remove_and_shift(removed_indices)
      return if removed_indices.empty?

      sorted = removed_indices.uniq.sort
      sorted.each { |idx| remove_doc(idx) }
      shift = ->(old) { old - (sorted.bsearch_index { |v| v >= old } || sorted.length) }
      first = sorted[0]
      @doc_field_count = @doc_field_count.to_h { |k, v| [k > first ? shift.call(k) : k, v] }
      @doc_term_field_hits = @doc_term_field_hits.to_h { |k, v| [k > first ? shift.call(k) : k, v] }
    end

    private

    def add_field(text, doc_idx, analyzer)
      tokens = analyzer.tokenize(text)
      return if tokens.empty?

      @field_count += 1
      @doc_field_count[doc_idx] = (@doc_field_count[doc_idx] || 0) + 1
      per_doc = (@doc_term_field_hits[doc_idx] ||= {})
      tokens.uniq.each do |term|
        per_doc[term] = (per_doc[term] || 0) + 1
        @df[term] = (@df[term] || 0) + 1
      end
    end

    def remove_doc(doc_idx)
      count = @doc_field_count[doc_idx]
      return if count.nil?

      @field_count -= count
      @doc_field_count.delete(doc_idx)
      per_doc = @doc_term_field_hits[doc_idx]
      return unless per_doc

      per_doc.each do |term, hits|
        nxt = (@df[term] || 0) - hits
        nxt <= 0 ? @df.delete(term) : @df[term] = nxt
      end
      @doc_term_field_hits.delete(doc_idx)
    end
  end

  # Token search (use_token_search: true): each query word is searched on its
  # own, fuzzily, and words that are rare in the collection count more (IDF).
  class TokenSearch
    MAX_MASK_TERMS = 31

    def self.condition(_pattern, options)
      options[:use_token_search]
    end

    def initialize(pattern, options)
      @options = options
      @analyzer = Analyzer.new(is_case_sensitive: options[:is_case_sensitive],
                               ignore_diacritics: options[:ignore_diacritics], tokenize: options[:tokenize])
      index = options[:_inverted_index]
      @term_searchers = []
      @idf_weights = []
      @analyzer.tokenize(pattern).each do |term|
        @term_searchers << BitapSearch.new(term, options.merge(ignore_location: true))
        doc_freq = index.df[term] || 0
        @idf_weights << Math.log(1 + ((index.field_count - doc_freq + 0.5) / (doc_freq + 0.5)))
      end
      @combine_all = options[:token_match].to_s == "all"
      @num_terms = @term_searchers.length
      @use_mask = @num_terms <= MAX_MASK_TERMS
    end

    def search_in(text)
      return { is_match: false, score: 1 } if @term_searchers.empty?

      all_indices = []
      weighted = 0.0
      max_possible = 0.0
      matched_count = 0
      matched_mask = 0
      matched_terms = @combine_all && !@use_mask ? {} : nil
      @term_searchers.each_with_index do |searcher, i|
        result = searcher.search_in(text)
        idf = @idf_weights[i]
        max_possible += idf
        next unless result[:is_match]

        matched_count += 1
        weighted += idf * (1 - result[:score])
        all_indices.concat(result[:indices]) if result[:indices]
        next unless @combine_all

        if @use_mask
          matched_mask |= 1 << i
        else
          matched_terms[i] = true
        end
      end
      return { is_match: false, score: 1 } if matched_count.zero?

      normalized = max_possible.positive? ? 1 - (weighted / max_possible) : 0
      result = { is_match: true, score: [0.001, normalized].max }
      result[:indices] = Bitap.merge_indices(all_indices) if @options[:include_matches] && !all_indices.empty?
      if @combine_all
        if @use_mask
          result[:matched_mask] = matched_mask
        else
          result[:matched_terms] = matched_terms.keys
        end
        result[:term_count] = @num_terms
      end
      result
    end
  end
end
