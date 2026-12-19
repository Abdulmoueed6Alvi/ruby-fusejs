# frozen_string_literal: true

require_relative "lib/fusejs/version"

Gem::Specification.new do |spec|
  spec.name = "fusejs"
  spec.version = FuseJS::VERSION
  spec.authors = ["Abdul Moueed Alvi"]
  spec.summary = "Fuzzy search for Ruby: a port of Fuse.js with the same results and index format."
  spec.description = "Lightweight fuzzy search over lists of strings or hashes, with weighted keys, nested paths, " \
                     "match highlighting, extended search operators, logical queries and token search. Results " \
                     "and scores match Fuse.js #{FuseJS::FUSE_VERSION}, and indexes built in Ruby load in the " \
                     "browser with Fuse.parseIndex."
  spec.homepage = "https://github.com/Abdulmoueed6Alvi/ruby-fusejs"
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 3.0"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.rb"] + %w[README.md LICENSE NOTICE CHANGELOG.md]
  spec.require_paths = ["lib"]
end
