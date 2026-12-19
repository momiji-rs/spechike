# frozen_string_literal: true

if ENV["COVERAGE"] == "1"
  require "simplecov"

  SimpleCov.start do
    enable_coverage :branch
    track_files "lib/**/*.rb"
    add_filter "/test/"
    minimum_coverage line: 95, branch: 90
  end
end

require "minitest/autorun"
require "spechike"
