# frozen_string_literal: true

require_relative "lib/spechike/version"

Gem::Specification.new do |spec|
  spec.name = "spechike"
  spec.version = SpecHike::VERSION
  spec.summary = "Formal verification for Ruby developers."
  spec.description = "Check finite inputs and state machines in Ruby, prove properties of pure methods with Lean, run TLA+ safety checks and replay counterexamples in Rails tests."
  spec.authors = ["SpecHike contributors"]
  spec.license = "MIT"
  spec.homepage = "https://github.com/momiji-rs/spechike"
  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "allowed_push_host" => "https://rubygems.org"
  }
  spec.required_ruby_version = ">= 3.2"
  spec.files = Dir["lib/**/*.rb", "lib/**/*.java", "exe/*", "examples/*", "README.md", "CHANGELOG.md", "LICENSE"]
  spec.bindir = "exe"
  spec.executables = ["spechike"]
end
