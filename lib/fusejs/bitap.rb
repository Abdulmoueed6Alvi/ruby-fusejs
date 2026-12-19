# frozen_string_literal: true

module FuseJS
  # @api private
  module Bitap
    MAX_BITS = 32

    module_function

    # Bit masks of where each code unit appears in the pattern.
    def pattern_alphabet(pattern_units)
      mask = {}
      len = pattern_units.length
      pattern_units.each_with_index { |unit, i| mask[unit] = (mask[unit] || 0) | (1 << (len - i - 1)) }
      mask
    end

    def convert_mask_to_indices(match_mask, min_match_char_length)
      indices = []
      start = -1
      i = 0
      len = match_mask.length
      while i < len
        match = match_mask[i]
        if match && start == -1
          start = i
        elsif !match && start != -1
          finish = i - 1
          indices << [start, finish] if finish - start + 1 >= min_match_char_length
          start = -1
        end
        i += 1
      end
      indices << [start, i - 1] if match_mask[i - 1] && i - start >= min_match_char_length
      indices
    end

    # The alphabet's masks for code units below 128, for fast lookups.
    def ascii_table(alphabet)
      table = Array.new(128, 0)
      alphabet.each { |unit, bits| table[unit] = bits if unit < 128 }
      table
    end

    def merge_indices(indices)
      return indices if indices.length <= 1

      sorted = indices.each_with_index.sort_by { |(a, b), i| [a, b, i] }.map { |pair, _| pair.dup }
      merged = [sorted[0]]
      sorted[1..].each do |curr|
        last = merged[-1]
        if curr[0] <= last[1] + 1
          last[1] = [last[1], curr[1]].max
        else
          merged << curr
        end
      end
      merged
    end

    # The Bitap search of one chunk (at most 32 code units) in a text.
    def search(text, text_units, pattern, pattern_units, alphabet, opts)
      raise ArgumentError, "Pattern length exceeds max of #{MAX_BITS}." if pattern_units.length > MAX_BITS

      location = opts[:location]
      distance = opts[:distance]
      threshold = opts[:threshold]
      find_all_matches = opts[:find_all_matches]
      min_match_char_length = opts[:min_match_char_length]
      include_matches = opts[:include_matches]
      ignore_location = opts[:ignore_location]

      pattern_len = pattern_units.length
      text_len = text_units.length
      expected_location = [0, [location, text_len].min].max
      current_threshold = threshold
      best_location = expected_location

      calc_score = lambda do |errors, current_location|
        accuracy = errors.to_f / pattern_len
        next accuracy if ignore_location

        proximity = (expected_location - current_location).abs
        next(proximity.zero? ? accuracy : 1) if distance.nil? || distance.zero?

        accuracy + (proximity.to_f / distance)
      end

      compute_matches = min_match_char_length > 1 || include_matches
      match_mask = compute_matches ? Array.new(text_len) : []

      while (index = pattern ? Util.index_of(text, pattern, best_location) : Util.index_of_units(text_units, pattern_units, best_location)) > -1
        score = calc_score.call(0, index)
        current_threshold = [score, current_threshold].min
        best_location = index + pattern_len
        pattern_len.times { |k| match_mask[index + k] = 1 } if compute_matches
      end

      best_location = -1
      last_bit_arr = []
      final_score = 1
      best_errors = 0
      bin_max = pattern_len + text_len
      mask = 1 << (pattern_len - 1)
      ascii = opts[:ascii] || ascii_table(alphabet)

      pattern_len.times do |i|
        bin_min = 0
        bin_mid = bin_max
        while bin_min < bin_mid
          if calc_score.call(i, expected_location + bin_mid) <= current_threshold
            bin_min = bin_mid
          else
            bin_max = bin_mid
          end
          bin_mid = (((bin_max - bin_min) / 2.0) + bin_min).floor
        end
        bin_max = bin_mid

        start = [1, expected_location - bin_mid + 1].max
        finish = find_all_matches ? text_len : [expected_location + bin_mid, text_len].min + pattern_len
        bit_arr = Array.new(finish + 2, 0)
        bit_arr[finish + 1] = (1 << i) - 1

        j = finish
        first_row = i.zero?
        while j >= start
          current_location = j - 1
          unit = text_units[current_location]
          char_match = unit.nil? ? 0 : (unit < 128 ? ascii[unit] : (alphabet[unit] || 0))
          bits = ((bit_arr[j + 1] << 1) | 1) & char_match
          unless first_row
            prev_next = last_bit_arr[j + 1] || 0
            bits |= ((prev_next | (last_bit_arr[j] || 0)) << 1) | 1 | prev_next
          end
          bit_arr[j] = bits
          if (bits & mask) != 0
            final_score = calc_score.call(i, current_location)
            if final_score <= current_threshold
              current_threshold = final_score
              best_location = current_location
              best_errors = i
              break if best_location <= expected_location

              start = [1, (2 * expected_location) - best_location].max
            end
          end
          j -= 1
        end

        break if calc_score.call(i + 1, expected_location) > current_threshold

        last_bit_arr = bit_arr
      end

      if compute_matches && best_location >= 0
        match_end = [text_len - 1, best_location + pattern_len - 1 + best_errors].min
        (best_location..match_end).each { |k| match_mask[k] = 1 if alphabet[text_units[k]] }
      end

      result = { is_match: best_location >= 0, score: [0.001, final_score].max }
      if compute_matches
        indices = convert_mask_to_indices(match_mask, min_match_char_length)
        if indices.empty?
          result[:is_match] = false
        elsif include_matches
          result[:indices] = indices
        end
      end
      result
    end
  end

  # Fuzzy search of one pattern in texts, with the Bitap algorithm.
  class BitapSearch
    attr_reader :pattern, :options

    def initialize(pattern, options = {})
      @options = Config::DEFAULTS.slice(:location, :threshold, :distance, :include_matches, :find_all_matches,
                                        :min_match_char_length, :is_case_sensitive, :ignore_diacritics,
                                        :ignore_location).merge(options.compact.slice(*Config::DEFAULTS.keys))
      pattern = Util.lowercase(pattern) unless @options[:is_case_sensitive]
      pattern = Diacritics.strip(pattern) if @options[:ignore_diacritics]
      @pattern = pattern
      @chunks = []
      return if pattern.empty?

      units = Util.units(pattern)
      len = units.length
      if len > Bitap::MAX_BITS
        i = 0
        remainder = len % Bitap::MAX_BITS
        finish = len - remainder
        while i < finish
          add_chunk(units[i, Bitap::MAX_BITS], i)
          i += Bitap::MAX_BITS
        end
        add_chunk(units[(len - Bitap::MAX_BITS)..], len - Bitap::MAX_BITS) if remainder.positive?
      else
        add_chunk(units, 0)
      end
    end

    def search_in(text)
      text = Util.lowercase(text) unless @options[:is_case_sensitive]
      text = Diacritics.strip(text) if @options[:ignore_diacritics]
      if @pattern == text
        length = Util.js_length(text)
        return { is_match: false, score: 1 } if length < @options[:min_match_char_length]

        result = { is_match: true, score: 0 }
        result[:indices] = [[0, length - 1]] if @options[:include_matches]
        return result
      end

      text_units = Util.units(text)
      all_indices = []
      total_score = 0
      has_matches = false
      @chunks.each do |chunk|
        res = Bitap.search(text, text_units, chunk[:pattern], chunk[:units], chunk[:alphabet],
                           location: @options[:location] + chunk[:start_index], distance: @options[:distance],
                           threshold: @options[:threshold], find_all_matches: @options[:find_all_matches],
                           min_match_char_length: @options[:min_match_char_length],
                           include_matches: @options[:include_matches], ignore_location: @options[:ignore_location],
                           ascii: chunk[:ascii])
        has_matches = true if res[:is_match]
        total_score += res[:score]
        all_indices.concat(res[:indices]) if res[:is_match] && res[:indices]
      end
      result = { is_match: has_matches, score: has_matches ? total_score / @chunks.length : 1 }
      result[:indices] = Bitap.merge_indices(all_indices) if has_matches && @options[:include_matches]
      result
    end

    private

    def add_chunk(units, start_index)
      pattern = units.pack("v*").force_encoding(Encoding::UTF_16LE).encode(Encoding::UTF_8)
      alphabet = Bitap.pattern_alphabet(units)
      @chunks << { pattern: pattern, units: units, alphabet: alphabet, ascii: Bitap.ascii_table(alphabet),
                   start_index: start_index }
    rescue EncodingError
      # A chunk boundary split a surrogate pair: search it by code units only.
      alphabet = Bitap.pattern_alphabet(units)
      @chunks << { pattern: nil, units: units, alphabet: alphabet, ascii: Bitap.ascii_table(alphabet),
                   start_index: start_index }
    end
  end
end
