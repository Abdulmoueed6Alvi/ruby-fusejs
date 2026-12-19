# Changelog

All notable changes to this project are documented in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/).

## [0.1.0] - 2026-12-19

### Added

- `FuseJS::Fuse` (and `FuseJS.new`), a port of Fuse.js 7.5.0: fuzzy search over strings and hashes/objects,
  weighted and nested keys, `get_fn`, threshold/location/distance/ignore_location, include_matches and
  include_score, min_match_char_length, find_all_matches, case and diacritics options, field-length norm,
  custom sorting and `limit`, `add`, `remove` and `remove_at`.
- Extended search operators, logical queries (`$and`, `$or`, `$path`/`$val`) and token search with IDF weights.
- `FuseJS.create_index` and `FuseJS.parse_index`, with the same JSON as Fuse.createIndex and Fuse.parseIndex.
- `FuseJS.match` and plugins through `FuseJS::Fuse.use`.
- Tests that run the same searches in Fuse.js with Node.js and compare results, scores, matches and index JSON.

[0.1.0]: https://github.com/Abdulmoueed6Alvi/ruby-fusejs/releases/tag/v0.1.0
