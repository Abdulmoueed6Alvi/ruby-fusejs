# frozen_string_literal: true

# Compares this gem with Fuse.js 7.5.0 by running test/js/compat.mjs with
# Node.js. Skipped when Node.js or the npm package are missing (install with:
# cd test/js && npm install). Set FUSEJS_REQUIRE_JS=1 to make a missing setup
# an error, as CI does.

require_relative "test_helper"
require "open3"

class JsCompatTest < Minitest::Test
  JS_DIR = File.expand_path("js", __dir__)
  HAVE_JS = system("node --version", out: File::NULL, err: File::NULL) &&
            File.directory?(File.join(JS_DIR, "node_modules", "fuse.js"))

  WORDS = %w[
    old man war lock artist html5 javascript ruby rails search fuzzy engine apple banana orange
    the of and a guide to programming patterns design café crème brûlée naïve résumé straße Ærø
    łódź Ελληνικά ΣΟΦΟΣ 東京 タワー اردو مرحبا über 2024 v1.2 C++ #tag e-mail co-op 😀smile 𝒜lpha
  ].freeze

  OPTION_SETS = [
    {},
    { "threshold" => 0.3 },
    { "includeMatches" => true },
    { "includeMatches" => true, "minMatchCharLength" => 2 },
    { "ignoreLocation" => true, "includeMatches" => true },
    { "findAllMatches" => true, "includeMatches" => true },
    { "location" => 5, "distance" => 10 },
    { "distance" => 0, "threshold" => 0.4 },
    { "isCaseSensitive" => true },
    { "ignoreDiacritics" => true, "includeMatches" => true },
    { "ignoreFieldNorm" => true },
    { "fieldNormWeight" => 2 },
    { "useExtendedSearch" => true, "includeMatches" => true },
    { "useTokenSearch" => true, "includeMatches" => true },
    { "useTokenSearch" => true, "tokenMatch" => "all" },
    { "shouldSort" => false },
    { "threshold" => 0.8, "includeMatches" => true }
  ].freeze

  def setup
    return if HAVE_JS
    raise "Node.js and test/js/node_modules/fuse.js are required" if ENV["FUSEJS_REQUIRE_JS"]

    skip "Node.js or the fuse.js npm package is not installed"
  end

  def run_js(scenarios)
    out, err, status = Open3.capture3("node", "compat.mjs", stdin_data: JSON.generate(scenarios), chdir: JS_DIR)
    raise "compat.mjs failed: #{err}" unless status.success?

    JSON.parse(out)
  end

  # -- random data ------------------------------------------------------------------

  def phrase(rng, min, max)
    Array.new(rng.rand(min..max)) { WORDS.sample(random: rng) }.join(" ")
  end

  def typo(rng, word)
    return word if word.length < 3

    chars = word.chars
    case rng.rand(4)
    when 0 then chars.delete_at(rng.rand(chars.length))
    when 1 then chars.insert(rng.rand(chars.length), "x")
    when 2 then chars[rng.rand(chars.length)] = "q"
    else
      i = rng.rand(chars.length - 1)
      chars[i], chars[i + 1] = chars[i + 1], chars[i]
    end
    chars.join
  end

  def make_books(rng, count)
    Array.new(count) do |i|
      book = { "title" => phrase(rng, 1, 6).capitalize, "author" => { "name" => phrase(rng, 1, 3) },
               "year" => rng.rand(1900..2025) }
      book["tags"] = Array.new(rng.rand(0..4)) { WORDS.sample(random: rng) } if rng.rand < 0.8
      book["tags"] << nil if book["tags"] && rng.rand < 0.1
      book["description"] = phrase(rng, 5, 25) if rng.rand < 0.6
      book["title"] = "" if i % 17 == 5
      book.delete("author") if i % 13 == 4
      book
    end
  end

  def make_queries(rng, docs_text, extended: false)
    queries = Array.new(14) do
      words = phrase(rng, 1, 3).split
      words = words.map { |w| rng.rand < 0.5 ? typo(rng, w) : w }
      { "query" => words.join(" ") }
    end
    queries << { "query" => docs_text.sample(random: rng).to_s[0, 50] }
    queries << { "query" => "#{phrase(rng, 6, 9)} long pattern beyond thirty two characters" }
    queries << { "query" => WORDS.sample(random: rng), "limit" => 3 }
    queries << { "query" => " " }
    if extended
      queries += ["=Old man", "'war", "!lock", "^the", "!^the", "guide$", "!guide$", "'café | ^ruby", "\"old man\" war",
                  "fuzzy !engine", "^a 'b"].map { |q| { "query" => q } }
    end
    queries
  end

  def logical_queries
    [
      { "$and" => [{ "title" => "old" }, { "author.name" => "man" }] },
      { "$or" => [{ "title" => "rubby" }, { "tags" => "fuzzy" }] },
      { "title" => "guide", "author.name" => "apple" },
      { "$and" => [{ "$path" => ["author", "name"], "$val" => "orange" }, { "$or" => [{ "title" => "war" }, { "title" => "lock" }] }] },
      { "$or" => ["search", { "title" => "design" }] }
    ].map { |q| { "query" => q } }
  end

  # -- comparing ------------------------------------------------------------------------

  def close?(a, b)
    return a.nil? && b.nil? if a.nil? || b.nil?

    (a - b).abs <= [1e-12, 1e-9 * [a.abs, b.abs].max].max
  end

  def ruby_results(scenario)
    options = scenario["options"] || {}
    index = scenario["index"] ? FuseJS.parse_index(scenario["index"]) : nil
    # Like Fuse.js, add and remove_at change the list passed in, so give each scenario its own copy.
    fuse = FuseJS.new(Marshal.load(Marshal.dump(scenario["docs"])), options, index)
    (scenario["operations"] || []).each do |op|
      case op["op"]
      when "add" then fuse.add(op["doc"])
      when "removeAt" then fuse.remove_at(op["index"])
      when "removeRefIndices" then fuse.remove { |_doc, i| op["indices"].include?(i) }
      end
    end
    results = (scenario["queries"] || []).map do |q|
      fuse.search(q["query"], limit: q["limit"])
    rescue ArgumentError => e
      { "error" => e.message }
    end
    { fuse: fuse, results: results }
  end

  def plain(results)
    results.map do |r|
      out = { "refIndex" => r[:ref_index], "score" => r[:score] }
      if r[:matches]
        out["matches"] = r[:matches].map do |m|
          h = { "indices" => m[:indices], "value" => m[:value] }
          h["key"] = m[:key] if m.key?(:key)
          h["refIndex"] = m[:ref_index] if m.key?(:ref_index)
          h
        end
      end
      out
    end
  end

  # Same results in the same order. Node's Math.pow and Ruby's ** can differ in
  # the last bit, so two results whose scores are equal in one language may be
  # a hair apart in the other; such near-ties may swap places, nothing else.
  def same_results?(rb, js)
    return false unless rb.length == js.length
    return false unless rb.map { |r| r["refIndex"] }.sort == js.map { |r| r["refIndex"] }.sort

    js_by = js.to_h { |r| [r["refIndex"], r] }
    return false unless rb.all? { |r| close?(r["score"], js_by[r["refIndex"]]["score"]) && r["matches"] == js_by[r["refIndex"]]["matches"] }

    rb.each_with_index.all? do |r, i|
      r["refIndex"] == js[i]["refIndex"] || close?(r["score"], js[i]["score"])
    end
  end

  def check(scenarios)
    js_all = run_js(scenarios)
    failures = []
    scenarios.zip(js_all).each_with_index do |(s, js), n|
      raise "JavaScript failed on scenario #{n}: #{js['error']}" if js["error"]

      rb = ruby_results(s)
      rb[:results].zip(js["results"]).each_with_index do |(r, j), qi|
        if j.is_a?(Hash) || r.is_a?(Hash)
          failures << [n, qi, s["queries"][qi], r, j] unless j.is_a?(Hash) && r.is_a?(Hash)
          next
        end
        rp = plain(r)
        failures << [n, qi, s["options"], s["queries"][qi], rp.first(3), j.first(3)] unless same_results?(rp, j)
      end
      index_json = rb[:fuse].get_index.to_json
      failures << [n, "index", index_json[0, 300], js["index"][0, 300]] unless index_json == js["index"]
    end
    assert_empty failures, failures.first(2).inspect[0, 3000]
  end

  def scenario(docs, options, queries, extra = {})
    { "docs" => docs, "options" => options, "queries" => queries }.merge(extra)
  end

  # -- tests --------------------------------------------------------------------------------

  def test_object_lists_with_every_option_set
    rng = Random.new(11)
    scenarios = OPTION_SETS.map do |options|
      docs = make_books(rng, 60)
      keys = rng.rand < 0.5 ? ["title", "author.name", "tags"] : [{ "name" => "title", "weight" => 2 }, "author.name", { "name" => "description", "weight" => 0.5 }, "tags"]
      texts = docs.map { |d| d["title"] }
      queries = make_queries(rng, texts, extended: options["useExtendedSearch"])
      queries += logical_queries unless options["useTokenSearch"]
      scenario(docs, options.merge("keys" => keys, "includeScore" => true), queries)
    end
    check(scenarios)
  end

  def test_string_lists_with_every_option_set
    rng = Random.new(23)
    scenarios = OPTION_SETS.map do |options|
      docs = Array.new(70) { phrase(rng, 1, 7) }
      docs[3] = "   "
      scenario(docs, options.merge("includeScore" => true), make_queries(rng, docs, extended: options["useExtendedSearch"]))
    end
    check(scenarios)
  end

  def test_more_random_seeds
    [3, 5, 7].each do |seed|
      rng = Random.new(seed)
      scenarios = Array.new(12) do |i|
        options = OPTION_SETS[(i + seed) % OPTION_SETS.length].merge("includeScore" => true)
        docs = make_books(rng, 40)
        scenario(docs, options.merge("keys" => ["title", "author.name", "tags", "description"]),
                 make_queries(rng, docs.map { |d| d["description"] || d["title"] }, extended: options["useExtendedSearch"]))
      end
      check(scenarios)
    end
  end

  def test_indexes_move_between_ruby_and_javascript
    rng = Random.new(31)
    docs = make_books(rng, 80)
    keys = [{ "name" => "title", "weight" => 3 }, "author.name", "tags"]
    queries = make_queries(rng, docs.map { |d| d["title"] })
    ruby_index = FuseJS.create_index(keys, docs).to_json
    js = run_js([scenario(docs, { "keys" => keys, "includeScore" => true, "includeMatches" => true }, queries,
                          "createIndexKeys" => keys)])[0]
    assert_equal js["created"], ruby_index, "Fuse.createIndex and FuseJS.create_index write the same JSON"
    # The Ruby index loaded in JavaScript, and the JavaScript index loaded in Ruby.
    check([scenario(docs, { "keys" => keys, "includeScore" => true, "includeMatches" => true }, queries, "index" => ruby_index),
           scenario(docs, { "keys" => keys, "includeScore" => true }, queries, "index" => js["created"])])
  end

  def test_adding_and_removing_documents
    rng = Random.new(41)
    docs = make_books(rng, 30)
    queries = make_queries(rng, docs.map { |d| d["title"] })
    operations = [
      { "op" => "add", "doc" => { "title" => "Fresh fuzzy guide", "author" => { "name" => "apple" } } },
      { "op" => "removeAt", "index" => 4 },
      { "op" => "removeRefIndices", "indices" => [0, 7, 8, 20] },
      { "op" => "add", "doc" => { "title" => "Another old war" } }
    ]
    check([scenario(docs, { "keys" => %w[title author.name], "includeScore" => true }, queries, "operations" => operations),
           scenario(docs, { "keys" => %w[title author.name], "includeScore" => true, "useTokenSearch" => true },
                    queries, "operations" => operations)])
  end

  def test_fuse_match
    pairs = [
      ["od man", "Old Man's War", {}], ["wrold", "hello world", { "includeMatches" => true }],
      ["café", "CAFE au lait", { "ignoreDiacritics" => true, "includeMatches" => true }],
      ["=exact", "exact", { "useExtendedSearch" => true }], ["'lock !man", "The Lock Artist", { "useExtendedSearch" => true }],
      ["a" * 40, "#{'a' * 39}b and more text", { "includeMatches" => true }], ["😀sm", "x 😀smile y", { "includeMatches" => true }],
      ["σοφος", "ΣΟΦΟΣ", {}], ["", "anything", {}]
    ]
    js = run_js([{ "docs" => [], "matches" => pairs.map { |p, t, o| { "pattern" => p, "text" => t, "options" => o } } }])[0]["matches"]
    pairs.zip(js).each do |(pattern, text, options), j|
      r = FuseJS.match(pattern, text, options)
      assert_equal j["isMatch"], r[:is_match], [pattern, text].inspect
      assert close?(j["score"], r[:score]), [pattern, text, j["score"], r[:score]].inspect
      j["indices"].nil? ? assert_nil(r[:indices]) : assert_equal(j["indices"], r[:indices], [pattern, text].inspect)
    end
  end
end
