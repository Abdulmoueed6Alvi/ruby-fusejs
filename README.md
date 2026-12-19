# fusejs

[![CI](https://github.com/Abdulmoueed6Alvi/ruby-fusejs/actions/workflows/ci.yml/badge.svg)](https://github.com/Abdulmoueed6Alvi/ruby-fusejs/actions/workflows/ci.yml)
[![Gem Version](https://img.shields.io/gem/v/fusejs.svg)](https://rubygems.org/gems/fusejs)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

Fuzzy search for Ruby: a port of [Fuse.js](https://www.fusejs.io/), one of the most popular fuzzy-search
libraries in JavaScript. Same options, same results, same scores and the same index format, so a Rails backend and a Fuse.js
frontend agree on what matches, and an index built in Ruby loads in the browser.

```ruby
require "fusejs"

books = [
  { "title" => "Old Man's War", "author" => { "name" => "John Scalzi" } },
  { "title" => "The Lock Artist", "author" => { "name" => "Steve Hamilton" } },
  { "title" => "HTML5", "author" => { "name" => "Remy Sharp" } }
]

fuse = FuseJS.new(books, keys: ["title", "author.name"], include_score: true)
fuse.search("old mans wr")
# => [{ item: { "title" => "Old Man's War", ... }, ref_index: 0, score: 0.61 }]
```

## Why

Fuse.js is everywhere in frontends: command palettes, search boxes, typo-tolerant filters. Ruby has fuzzy matching
gems, but none behaves like Fuse.js, so a server-side search (an API endpoint, a Rails view, a CLI) gave different
results from the same search in the browser. No gem ported Fuse.js until this one.

- **Same results as Fuse.js 7.5.0.** The tests run hundreds of searches over random data with every option in both
  Ruby and Node.js and compare the results, their order, the scores and the match positions.
- **Same index.** `FuseJS.create_index(...).to_json` writes exactly what `Fuse.createIndex` writes, and
  `FuseJS.parse_index` reads what `JSON.stringify(fuse.getIndex())` writes.
- **Everything in Fuse.js.** Weighted and nested keys, match highlighting, extended search operators, logical
  queries, token search, diacritics folding, `add`/`remove`, `limit` and custom sorting.
- **Pure Ruby, no dependencies.** Ruby 3.0 or newer.

## Install

```sh
bundle add fusejs
```

## Usage

### Lists of strings or of hashes

```ruby
FuseJS.new(["Old Man's War", "The Lock Artist"]).search("od man")
# => [{ item: "Old Man's War", ref_index: 0 }]

fuse = FuseJS.new(books, keys: [
  { name: "title", weight: 2 },   # title matches count twice
  "author.name",                  # nested keys, with dots...
  %w[author name]                 # ...or as an array
])
```

Documents can be hashes with string or symbol keys, or objects whose methods return the values (a Struct, an
ActiveRecord model). Arrays of values are searched item by item, and numbers are searched as text.

### Options

Every Fuse.js option is here, in snake_case (Fuse.js's camelCase names work too).

| Option | Default | Meaning |
|---|---|---|
| `keys` | `[]` | Keys to search; strings, arrays, or `{ name:, weight:, get_fn: }` |
| `threshold` | `0.6` | 0.0 needs a perfect match, 1.0 matches anything |
| `location` | `0` | Where in the text the match is expected |
| `distance` | `100` | How far from `location` a match may be (with `threshold`) |
| `ignore_location` | `false` | Search the whole text, whatever its length |
| `include_score` | `false` | Add `:score` (0 is perfect) to each result |
| `include_matches` | `false` | Add `:matches` with the matched character ranges |
| `min_match_char_length` | `1` | Shorter matched ranges are ignored |
| `find_all_matches` | `false` | Keep searching after a perfect match |
| `is_case_sensitive` | `false` | Match upper and lower case exactly |
| `ignore_diacritics` | `false` | Treat "café" and "cafe" the same |
| `should_sort` | `true` | Sort results by score |
| `sort_fn` | by score | `->(a, b) { ... }` comparing two results |
| `use_extended_search` | `false` | Enable the operators below |
| `use_token_search` | `false` | Search each query word on its own, weighting rare words |
| `token_match` | `"any"` | With token search, `"all"` requires every query word |
| `get_fn` | key paths | `->(doc, path) { ... }` reading a key's value |
| `ignore_field_norm` | `false` | Do not favor matches in shorter fields |
| `field_norm_weight` | `1` | How much shorter fields are favored |

```ruby
fuse.search("scalzi", limit: 5)
```

### Match positions, for highlighting

```ruby
fuse = FuseJS.new(books, keys: ["title"], include_matches: true)
fuse.search("lock")[0][:matches]
# => [{ indices: [[4, 7]], value: "The Lock Artist", key: "title" }]
```

Positions count UTF-16 code units, as in JavaScript, so they line up with the same text in the browser.

### Extended search

```ruby
fuse = FuseJS.new(books, keys: ["title"], use_extended_search: true)
fuse.search("'man !lock")        # includes "man" and does not include "lock"
fuse.search("^the | html$")      # starts with "the", or ends with "html"
fuse.search('="HTML5"')          # exactly "HTML5"
```

| Token | Matches |
|---|---|
| `jscript` | fuzzy match |
| `=scheme` | exact match |
| `'python` | includes |
| `!ruby` | does not include |
| `^java` | starts with |
| `!^erlang` | does not start with |
| `.js$` | ends with |
| `!.go$` | does not end with |

A space means AND and `|` means OR. Wrap a term in double quotes to keep spaces in it.

### Logical queries

```ruby
fuse.search({ "$and" => [{ "author.name" => "scalzi" }, { "$or" => [{ "title" => "war" }, { "title" => "lock" }] }] })
fuse.search({ "$and" => [{ "$path" => ["author", "name"], "$val" => "hamilton" }] })
```

### Token search

```ruby
fuse = FuseJS.new(articles, keys: ["title", "body"], use_token_search: true, token_match: "all")
fuse.search("distributed lock dynamodb")
```

Each word is matched fuzzily on its own, and words that are rare in the collection count more.

### Indexes: build once, or build in Ruby and search in the browser

```ruby
index = FuseJS.create_index(["title", "author.name"], books)
File.write("public/search-index.json", index.to_json)

fuse = FuseJS.new(books, { keys: ["title", "author.name"] }, index)
```

```js
import Fuse from 'fuse.js'

const index = Fuse.parseIndex(await (await fetch('/search-index.json')).json())
const fuse = new Fuse(books, { keys: ['title', 'author.name'] }, index)
```

`FuseJS.parse_index(json)` loads an index saved by Fuse.js.

### Changing the list

```ruby
fuse.add({ "title" => "Neuromancer" })
fuse.remove { |doc, index| doc["title"].start_with?("The") }   # returns the removed documents
fuse.remove_at(0)
```

As in Fuse.js, `add` and `remove_at` also change the array you passed in.

### One text

```ruby
FuseJS.match("wrold", "hello world", include_matches: true)
# => { is_match: true, score: 0.46, indices: [[6, 10]] }
```

## Speed

It is pure Ruby, about ten times slower than Fuse.js in Node. A search over 10,000 short titles takes around
200 ms on a laptop. For bigger lists, narrow the list first (by category, by a database query) or cache results.

## Differences from Fuse.js

- Results are hashes with symbol keys: `:item`, `:ref_index`, `:score`, `:matches` (`:indices`, `:value`, `:key`,
  `:ref_index`).
- `search(query, limit: 5)` takes the limit as a keyword.
- Scores can differ from Fuse.js in the last digit (Node and Ruby compute powers slightly differently), so two
  results with equal scores in one may swap places in the other.

## Development

```sh
bundle install
cd test/js && npm install && cd ../..   # Fuse.js 7.5.0, for the compatibility tests
bundle exec rake test
```

## License

Apache-2.0, like Fuse.js, which this gem ports; see [LICENSE](LICENSE) and [NOTICE](NOTICE).
