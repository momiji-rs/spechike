# frozen_string_literal: true

require "spechike"
require "rspec/expectations"

module SpecHike
  module TraceDiff
    module_function

    def first(expected, actual)
      raise ArgumentError, "Expected two trace arrays" unless expected.is_a?(Array) && actual.is_a?(Array)

      [expected.size, actual.size].max.times do |index|
        position = "step #{index + 1}"
        return "#{position} unexpected #{actual[index].inspect}" if index >= expected.size
        return "#{position} missing #{expected[index].inspect}" if index >= actual.size

        left, right = expected[index], actual[index]
        next if left == right

        if left.is_a?(Hash) && right.is_a?(Hash)
          key = (left.keys | right.keys).find { |k| left.key?(k) != right.key?(k) || left[k] != right[k] }
          action = left["action"] || left[:action]
          position = [position, action, key].compact.join(" ")
          left = left.fetch(key, :missing)
          right = right.fetch(key, :missing)
        end
        return "#{position} expected #{left.inspect}, got #{right.inspect}"
      end
      nil
    end
  end
end

RSpec::Matchers.define :pass_verification do
  match { |result| result.passed? }
  failure_message { |result| SpecHike::Violation.new(result).message }
end

RSpec::Matchers.define :violate_invariant do |name|
  match { |result| result.violated? && result.violated_invariants.include?(name.to_s) }

  failure_message do |result|
    if result.violated?
      "expected violation of #{name}, got #{result.violated_invariants.join(", ")}"
    else
      "expected #{name} to be violated, but verification passed"
    end
  end
end

RSpec::Matchers.define :match_trace do |expected|
  match do |events|
    @difference = SpecHike::TraceDiff.first(expected, events)
    @difference.nil?
  end
  failure_message { @difference }
end
