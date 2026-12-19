# frozen_string_literal: true

module FuseJS
  # Extended search: a small query language (use_extended_search: true).
  #
  #   jscript        fuzzy match
  #   =scheme        exact match
  #   'python        includes
  #   !ruby          does not include
  #   ^java          starts with
  #   !^earlang      does not start with
  #   .js$           ends with
  #   !.go$          does not end with
  #
  # A space means AND, a | means OR, and "double quotes" keep spaces in a term.
  class ExtendedSearch
    MULTI_MATCH_TYPES = %w[fuzzy include].freeze

    # @api private
    Matcher = Struct.new(:type, :multi, :single)

    MATCHERS = [
      Matcher.new("exact", /\A="(.*)"\z/m, /\A=(.*)\z/m),
      Matcher.new("include", /\A'"(.*)"\z/m, /\A'(.*)\z/m),
      Matcher.new("prefix-exact", /\A\^"(.*)"\z/m, /\A\^(.*)\z/m),
      Matcher.new("inverse-prefix-exact", /\A!\^"(.*)"\z/m, /\A!\^(.*)\z/m),
      Matcher.new("inverse-suffix-exact", /\A!"(.*)"\$\z/m, /\A!(.*)\$\z/m),
      Matcher.new("suffix-exact", /\A"(.*)"\$\z/m, /\A(.*)\$\z/m),
      Matcher.new("inverse-exact", /\A!"(.*)"\z/m, /\A!(.*)\z/m),
      Matcher.new("fuzzy", /\A"(.*)"\z/m, /\A(.*)\z/m)
    ].freeze

    # @api private
    # One term of the query, with its match type.
    class Term
      attr_reader :type

      def initialize(type, pattern, options)
        @type = type
        @pattern = pattern
        @length = Util.js_length(pattern)
        @bitap = BitapSearch.new(pattern, options) if type == "fuzzy"
      end

      def search(text)
        case @type
        when "exact"
          match = text == @pattern
          { is_match: match, score: match ? 0 : 1, indices: [0, @length - 1] }
        when "include"
          indices = []
          location = 0
          while (index = Util.index_of(text, @pattern, location)) > -1
            location = index + @length
            indices << [index, location - 1]
          end
          { is_match: !indices.empty?, score: indices.empty? ? 1 : 0, indices: indices }
        when "prefix-exact"
          match = text.start_with?(@pattern)
          { is_match: match, score: match ? 0 : 1, indices: [0, @length - 1] }
        when "inverse-prefix-exact"
          match = !text.start_with?(@pattern)
          { is_match: match, score: match ? 0 : 1, indices: [0, Util.js_length(text) - 1] }
        when "inverse-suffix-exact"
          match = !text.end_with?(@pattern)
          { is_match: match, score: match ? 0 : 1, indices: [0, Util.js_length(text) - 1] }
        when "suffix-exact"
          match = text.end_with?(@pattern)
          length = Util.js_length(text)
          { is_match: match, score: match ? 0 : 1, indices: [length - @length, length - 1] }
        when "inverse-exact"
          match = Util.index_of(text, @pattern) == -1
          { is_match: match, score: match ? 0 : 1, indices: [0, Util.js_length(text) - 1] }
        else
          @bitap.search_in(text)
        end
      end
    end

    def self.condition(_pattern, options)
      options[:use_extended_search]
    end

    # Splits on spaces, keeping "quoted terms" (and "quoted"$) together, as Fuse.js does.
    def self.tokenize(pattern)
      tokens = []
      len = pattern.length
      i = 0
      while i < len
        i += 1 while i < len && pattern[i] == " "
        break if i >= len

        j = i
        j += 1 while j < len && pattern[j] != " " && pattern[j] != "\""
        if j < len && pattern[j] == "\""
          j += 1
          while j < len
            if pattern[j] == "\""
              nxt = j + 1
              if nxt >= len || pattern[nxt] == " "
                j += 1
                break
              end
              if pattern[nxt] == "$" && (nxt + 1 >= len || pattern[nxt + 1] == " ")
                j += 2
                break
              end
            end
            j += 1
          end
        else
          j += 1 while j < len && pattern[j] != " "
        end
        tokens << pattern[i...j]
        i = j
      end
      tokens
    end

    def self.parse_query(pattern, options)
      pattern.gsub("\\|", "\u0000").split("|", -1).map do |item|
        query = tokenize(item.gsub("\u0000", "|").strip).reject { |token| token.nil? || token.strip.empty? }
        query.filter_map do |token|
          term = nil
          MATCHERS.each do |m|
            found = token.match(m.multi)
            if found && !found[1].empty?
              term = Term.new(m.type, found[1], options)
              break
            end
          end
          unless term
            MATCHERS.each do |m|
              found = token.match(m.single)
              if found && !found[1].empty?
                term = Term.new(m.type, found[1], options)
                break
              end
            end
          end
          term
        end
      end
    end

    def initialize(pattern, options = {})
      @options = Config::DEFAULTS.merge(options.compact.slice(*Config::DEFAULTS.keys))
      pattern = Util.lowercase(pattern) unless @options[:is_case_sensitive]
      pattern = Diacritics.strip(pattern) if @options[:ignore_diacritics]
      @pattern = pattern
      @query = ExtendedSearch.parse_query(pattern, @options)
    end

    def search_in(text)
      return { is_match: false, score: 1 } if @query.nil?

      text = Util.lowercase(text) unless @options[:is_case_sensitive]
      text = Diacritics.strip(text) if @options[:ignore_diacritics]
      @query.each do |searchers|
        all_indices = []
        num_matches = 0
        total_score = 0
        has_inverse = false
        searchers.each do |matcher|
          res = matcher.search(text)
          if res[:is_match]
            num_matches += 1
            total_score += res[:score]
            has_inverse = true if matcher.type.start_with?("inverse")
            if @options[:include_matches]
              if MULTI_MATCH_TYPES.include?(matcher.type)
                all_indices.concat(res[:indices] || [])
              else
                all_indices << res[:indices]
              end
            end
          else
            total_score = 0
            num_matches = 0
            all_indices = []
            has_inverse = false
            break
          end
        end
        next if num_matches.zero?

        result = { is_match: true, score: total_score.to_f / num_matches }
        result[:has_inverse] = true if has_inverse
        result[:indices] = Bitap.merge_indices(all_indices) if @options[:include_matches]
        return result
      end
      { is_match: false, score: 1 }
    end
  end
end
