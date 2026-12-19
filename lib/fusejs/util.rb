# frozen_string_literal: true

module FuseJS
  # @api private
  # String helpers that behave like JavaScript's, which counts and indexes
  # strings in UTF-16 code units.
  module Util
    module_function

    # The text as UTF-16 code units (Integers), as JavaScript indexes a string.
    def units(text)
      text.ascii_only? ? text.bytes : text.encode(Encoding::UTF_16LE).unpack("v*")
    end

    # JavaScript's String#length.
    def js_length(text)
      return text.bytesize if text.ascii_only?

      text.length + text.each_char.count { |c| c.ord > 0xFFFF }
    end

    # JavaScript's text.indexOf(pattern, from), in code units.
    def index_of(text, pattern, from = 0)
      from = 0 if from.negative?
      if text.ascii_only? && pattern.ascii_only?
        return -1 if from > text.bytesize

        return text.b.index(pattern.b, from) || -1
      end
      t = text.encode(Encoding::UTF_16LE).b
      p = pattern.encode(Encoding::UTF_16LE).b
      return -1 if from * 2 > t.bytesize

      pos = t.index(p, from * 2)
      pos = t.index(p, pos + 1) while pos&.odd?
      pos.nil? ? -1 : pos / 2
    end

    # indexOf over arrays of code units.
    def index_of_units(text_units, pattern_units, from = 0)
      from = 0 if from.negative?
      last = text_units.length - pattern_units.length
      (from..last).each { |i| return i if text_units[i, pattern_units.length] == pattern_units }
      -1
    end

    # JavaScript's String#toLowerCase, including the final-sigma rule Ruby's
    # downcase leaves out ("ΣΑΣ" -> "σας").
    def lowercase(text)
      return text.downcase unless text.include?("Σ")

      chars = text.chars
      chars.each_with_index.map do |c, i|
        next c.downcase unless c == "Σ"

        final_sigma?(chars, i) ? "ς" : "σ"
      end.join
    end

    CASED = /[\p{Ll}\p{Lu}\p{Lt}]/
    CASE_IGNORABLE = /[\p{Mn}\p{Me}\p{Cf}\p{Lm}\p{Sk}'.:\u00B7\u2018\u2019\u2024\uFE52\uFF07\uFF0E]/

    def final_sigma?(chars, index)
      before = index - 1
      before -= 1 while before >= 0 && chars[before].match?(CASE_IGNORABLE)
      return false unless before >= 0 && chars[before].match?(CASED)

      after = index + 1
      after += 1 while after < chars.length && chars[after].match?(CASE_IGNORABLE)
      !(after < chars.length && chars[after].match?(CASED))
    end

    # JavaScript's String#trim: is the text only whitespace?
    def blank?(text)
      text.match?(/\A[\s\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]*\z/)
    end

    # How Fuse.js turns a value into text (JavaScript's String(value)).
    def to_js_string(value)
      case value
      when nil then ""
      when String then value
      when Symbol then value.to_s
      when true then "true"
      when false then "false"
      when Integer then value.to_s
      when Float
        if value.nan? then "NaN"
        elsif value.infinite? then value.positive? ? "Infinity" : "-Infinity"
        elsif value.zero? then (1.0 / value).negative? ? "-0" : "0"
        elsif value == value.round && value.abs < 1e21 then value.to_i.to_s
        else
          value.to_s.sub(/\.0e/, "e").sub(/e\+?/, "e+").sub("e+-", "e-")
        end
      else value.to_s
      end
    end

    def js_round(value)
      (value + 0.5).floor
    end

    # Floats that are whole numbers written as JavaScript writes them (1.0 -> 1).
    def js_number(value)
      value.is_a?(Float) && value.finite? && value == value.round ? value.to_i : value
    end
  end
end
