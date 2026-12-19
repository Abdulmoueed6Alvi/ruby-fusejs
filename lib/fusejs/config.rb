# frozen_string_literal: true

module FuseJS
  # Fuse.js's options and their defaults, with Ruby names.
  module Config
    DEFAULTS = {
      # basic
      is_case_sensitive: false,
      ignore_diacritics: false,
      include_score: false,
      keys: [],
      should_sort: true,
      sort_fn: nil, # default: by score, then by position in the list
      # match
      include_matches: false,
      find_all_matches: false,
      min_match_char_length: 1,
      # fuzzy
      location: 0,
      threshold: 0.6,
      distance: 100,
      # advanced
      use_extended_search: false,
      use_token_search: false,
      tokenize: nil,
      token_match: "any",
      get_fn: nil, # default: FuseJS::Get
      ignore_location: false,
      ignore_field_norm: false,
      field_norm_weight: 1
    }.freeze

    # Fuse.js's camelCase names, accepted too.
    CAMEL_CASE = {
      isCaseSensitive: :is_case_sensitive, ignoreDiacritics: :ignore_diacritics, includeScore: :include_score,
      shouldSort: :should_sort, sortFn: :sort_fn, includeMatches: :include_matches,
      findAllMatches: :find_all_matches, minMatchCharLength: :min_match_char_length,
      useExtendedSearch: :use_extended_search, useTokenSearch: :use_token_search, tokenMatch: :token_match,
      getFn: :get_fn, ignoreLocation: :ignore_location, ignoreFieldNorm: :ignore_field_norm,
      fieldNormWeight: :field_norm_weight
    }.freeze

    module_function

    def normalize(options)
      out = {}
      (options || {}).each do |key, value|
        name = CAMEL_CASE.fetch(key.to_sym, key.to_sym)
        raise ArgumentError, "Unknown Fuse option: #{key}" unless DEFAULTS.key?(name)

        out[name] = value
      end
      out
    end

    def merged(options)
      DEFAULTS.merge(normalize(options))
    end
  end
end
