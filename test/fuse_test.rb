# frozen_string_literal: true

require_relative "test_helper"

class FuseTest < Minitest::Test
  BOOKS = [
    { "title" => "Old Man's War", "author" => { "firstName" => "John", "lastName" => "Scalzi" }, "tags" => ["fiction"] },
    { "title" => "The Lock Artist", "author" => { "firstName" => "Steve", "lastName" => "Hamilton" }, "tags" => ["thriller"] },
    { "title" => "HTML5", "author" => { "firstName" => "Remy", "lastName" => "Sharp" }, "tags" => %w[web dev] },
    { "title" => "Right Ho Jeeves", "author" => { "firstName" => "P.D", "lastName" => "Woodhouse" } }
  ].freeze

  def refs(results) = results.map { |r| r[:ref_index] }

  def test_string_list
    fuse = FuseJS.new(["Old Man's War", "The Lock Artist", "HTML5"], include_score: true)
    results = fuse.search("od man")
    assert_equal [0], refs(results)
    assert_equal "Old Man's War", results[0][:item]
    assert_in_delta 0.3556, results[0][:score], 0.0001
  end

  def test_keys_and_nested_paths
    fuse = FuseJS.new(BOOKS, keys: ["title", "author.firstName", %w[author lastName]])
    assert_equal [0, 1], refs(fuse.search("jon")) # the same as Fuse.js: "jon" is close to "Hamilton" too
    assert_equal 1, refs(fuse.search("hamiltn")).first
    assert_equal 2, refs(fuse.search("html")).first
  end

  def test_weights
    books = [{ "title" => "Ruby", "description" => "A JavaScript guide" }, { "title" => "JavaScript", "description" => "about Ruby" }]
    by_title = FuseJS.new(books, keys: [{ name: "title", weight: 3 }, "description"]).search("ruby")
    assert_equal 0, by_title[0][:ref_index]
    assert_raises(ArgumentError) { FuseJS.new(books, keys: [{ name: "title", weight: 0 }]) }
    assert_raises(ArgumentError) { FuseJS.new(books, keys: [{ weight: 1 }]) }
  end

  def test_include_matches_and_score
    fuse = FuseJS.new(BOOKS, keys: %w[title tags], include_matches: true, include_score: true)
    result = fuse.search("thriller")[0]
    assert_equal 1, result[:ref_index]
    assert_equal [{ indices: [[0, 7]], value: "thriller", key: "tags", ref_index: 0 }], result[:matches]
    assert_operator result[:score], :<, 0.01
  end

  def test_threshold_location_and_ignore_location
    list = ["#{'x' * 200} lock"]
    assert_empty FuseJS.new(list).search("lock")
    assert_equal [0], refs(FuseJS.new(list, ignore_location: true).search("lock"))
    assert_equal [0], refs(FuseJS.new(list, location: 201).search("lock"))
    assert_empty FuseJS.new(["apple"], threshold: 0.0).search("aple")
    assert_equal [0], refs(FuseJS.new(["apple"], threshold: 0.5).search("aple"))
  end

  def test_case_and_diacritics
    assert_empty FuseJS.new(["Zürich"], is_case_sensitive: true, threshold: 0.0).search("zürich")
    assert_equal [0], refs(FuseJS.new(["Zürich"], ignore_diacritics: true, threshold: 0.0).search("zurich"))
    assert_equal [0], refs(FuseJS.new(["ΣΟΦΟΣ"], threshold: 0.0).search("σοφος"))
  end

  def test_extended_search
    fuse = FuseJS.new(BOOKS, keys: %w[title author.lastName], use_extended_search: true)
    assert_equal [1], refs(fuse.search("'Lock"))
    assert_equal [2], refs(fuse.search("=html5"))
    assert_equal [0, 3].sort, refs(fuse.search("!lock !html !right | ^right")).sort - [1, 2]
    assert_equal [3], refs(fuse.search("jeeves$"))
    assert_equal [1, 2].sort, refs(fuse.search("^the | ^html")).sort
  end

  def test_logical_queries
    fuse = FuseJS.new(BOOKS, keys: ["title", "author.lastName", "tags"])
    assert_equal 0, refs(fuse.search({ "$and" => [{ "title" => "old" }, { "author.lastName" => "scalzi" }] })).first
    assert_equal [1, 2, 3], refs(fuse.search({ "$or" => [{ "tags" => "thriller" }, { "title" => "html" }] })) # as in Fuse.js
    assert_equal 0, refs(fuse.search({ :$and => [{ "$path" => %w[author lastName], "$val" => "scalz" }] })).first
    assert_raises(ArgumentError) { fuse.search({ "title" => 1 }) }
  end

  def test_token_search
    docs = ["the quick brown fox", "the lazy dog", "a quick dog", "the the the"]
    any = FuseJS.new(docs, use_token_search: true, include_score: true).search("quick dog")
    assert_equal 2, any[0][:ref_index]
    all = FuseJS.new(docs, use_token_search: true, token_match: "all").search("quick dog")
    assert_equal [2], refs(all)
    assert_raises(ArgumentError) { FuseJS.match("x", "x", use_token_search: true) }
  end

  def test_limit_sort_and_empty_query
    fuse = FuseJS.new(%w[apple apply ample maple], include_score: true)
    assert_equal 2, fuse.search("appl", limit: 2).length
    assert_equal [0, 1, 2, 3], refs(fuse.search(""))
    assert_equal 2, fuse.search("  ", limit: 2).length
    unsorted = FuseJS.new(%w[ample apple], should_sort: false).search("apple")
    assert_equal [0, 1], refs(unsorted)
    reversed = FuseJS.new(%w[apple ample], sort_fn: ->(a, b) { b[:score] <=> a[:score] }).search("apple")
    assert_equal [1, 0], refs(reversed)
  end

  def test_add_remove_and_remove_at
    docs = %w[apple banana cherry]
    fuse = FuseJS.new(docs)
    fuse.add("apricot")
    assert_equal %w[apple banana cherry apricot], docs, "like Fuse.js, the list passed in is updated"
    assert_equal [3], refs(fuse.search("apricot"))
    assert_equal "banana", fuse.remove_at(1)
    assert_equal ["cherry"], fuse.remove { |doc| doc.start_with?("c") }
    assert_equal [1], refs(fuse.search("apricot"))
    assert_raises(ArgumentError) { fuse.remove_at(10) }
  end

  def test_symbol_keys_objects_and_get_fn
    book = Struct.new(:title, :author)
    fuse = FuseJS.new([book.new("Dune", "Frank Herbert"), book.new("Emma", "Jane Austen")], keys: %w[title author])
    assert_equal [0], refs(fuse.search("herbert"))
    sym = FuseJS.new([{ title: "Dune" }, { title: "Emma" }], keys: [:title])
    assert_equal [1], refs(sym.search("emma"))
    custom = FuseJS.new([{ "t" => "Dune" }], keys: [{ name: "title", get_fn: ->(doc) { doc["t"].upcase } }])
    assert_equal [0], refs(custom.search("dune"))
    numbers = FuseJS.new([{ "year" => 1984 }, { "year" => 2001.0 }], keys: ["year"], threshold: 0.0)
    assert_equal [1], refs(numbers.search("2001"))
  end

  def test_index_round_trip
    index = FuseJS.create_index(["title", "author.lastName"], BOOKS)
    json = index.to_json
    assert_includes json, %("keys":[{"path":["title"],"id":"title","weight":1,"src":"title"})
    loaded = FuseJS.parse_index(json)
    a = FuseJS.new(BOOKS, { keys: ["title", "author.lastName"], include_score: true }, loaded).search("scalzi")
    b = FuseJS.new(BOOKS, keys: ["title", "author.lastName"], include_score: true).search("scalzi")
    assert_equal b, a
    assert_raises(ArgumentError) { FuseJS.new(BOOKS, {}, "not an index") }
  end

  def test_match_and_long_patterns
    result = FuseJS.match("wrold", "hello world", include_matches: true)
    assert result[:is_match]
    assert_equal [[6, 10]], result[:indices]
    long = "#{'abc ' * 20}tail"
    assert FuseJS.match(long, "#{long} and more")[:is_match]
    assert_equal 1, FuseJS.match("", "x")[:score]
  end

  def test_camel_case_options_and_unknown_options
    fuse = FuseJS.new(["Old Man's War"], includeScore: true, ignoreLocation: true)
    assert fuse.search("war")[0].key?(:score)
    assert_raises(ArgumentError) { FuseJS.new([], treshold: 0.2) }
  end

  def test_plugins
    exact = Class.new do
      def self.condition(pattern, _options) = pattern.start_with?("exact:")
      def initialize(pattern, _options) = (@pattern = pattern.delete_prefix("exact:"))
      def search_in(text) = text == @pattern ? { is_match: true, score: 0 } : { is_match: false, score: 1 }
    end
    FuseJS::Fuse.use(exact)
    assert_equal [1], refs(FuseJS.new(%w[apple apples]).search("exact:apples"))
  ensure
    FuseJS::Fuse.searchers.delete(exact)
  end
end
