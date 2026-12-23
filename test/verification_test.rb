# frozen_string_literal: true

require_relative "test_helper"
require "open3"

class VerificationTest < Minitest::Test
  def test_rspec_examples_fail_on_violated_and_uncovered_rules
    source = <<~RUBY
      require "spechike/rspec"

      RSpec.describe "guards" do
        extend SpecHike::Examples
        verify "impossible" do
          domain :n, 1..2
          invariant(:Zero, when: ->(n:) { n.zero? }) { true }
        end
        verify "false" do
          domain :n, 1..2
          invariant(:Even) { |n:| n.even? }
        end
      end
    RUBY
    log, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "-rrspec/autorun", "-e", source)
    assert_equal 1, status.exitstatus, log
    assert_match(/2 examples, 2 failures/, log)
    assert_match(/Uncovered invariants: Zero/, log)
    assert_match(/Even violated/, log)
  end

  def test_interrupted_or_invalid_declarations_cannot_leave_a_passing_report
    report = SpecHike::Report.new
    report.exhaustive(:first, n: [1]) { { Valid: true } }
    assert report.passed?
    SpecHike.verify(:stopped, report: report) { break }
    refute report.passed?
    assert_equal "incomplete", report.to_h[:checks].fetch("stopped")[:status]
    assert_raises(ArgumentError) { SpecHike.verify(:empty, report: report) {} }
    assert_raises(ArgumentError) { SpecHike.verify(:missing, report: report) }
    assert_raises(ArgumentError) { SpecHike.verify(:invalid, report: report) { domain :actual, [1] } }
    %w[empty missing invalid].each do |name|
      assert_equal "error", report.to_h[:checks].fetch(name)[:status]
    end
    assert_raises(SpecHike::Error) { report.verify! }
  end

  def test_observe_once_per_combination_and_record_the_same_counts_as_the_core
    seen = []
    report = SpecHike::Report.new
    result = SpecHike.verify("square", report: report) do
      domain :n, -2..2
      observe do |n:|
        seen << n
        n * n
      end
      invariant(:Nonnegative) { |actual:, **| actual >= 0 }
      invariant :Positive, when: ->(n:, **) { n != 0 } do |actual:, **|
        actual > 0
      end
      invariant(:Missing, when: ->(actual:, **) { actual > 4 }) { raise }
    end
    assert_equal [-2, -1, 0, 1, 2], seen
    assert_equal({ "Nonnegative" => 5, "Positive" => 4, "Missing" => 0 }, result.applicable)
    assert result.uncovered?
    assert_equal "uncovered", report.to_h[:checks]["square"][:status]
  end

  def test_explicit_builder_dependent_domains_and_counterexample
    result = SpecHike.verify(:capacity) do |plan|
      plan.domain :stock, 0..3
      plan.domain(:order) { |stock:| 1..stock }
      plan.invariant(:Spare) { |stock:, order:| order < stock }
    end
    assert_equal 6, result.checked
    assert_equal 3, result.failed_cases
    assert_equal({ stock: 1, order: 1 }, result.counterexamples.fetch("Spare"))
    assert_raises(SpecHike::Error) do
      SpecHike.verify(:limited, limit: 1) do
        domain :n, 0..1
        invariant(:OK) { true }
      end
    end
  end

  def test_invalid_declarations_fail_before_visiting_inputs
    assert_raises(ArgumentError) { SpecHike.verify(:empty) }
    assert_raises(ArgumentError) { SpecHike.verify(:empty) {} }
    [
      proc { domain :limit, [1] },
      proc { domain :actual, [1] },
      proc { domain :n, [2] },
      proc { domain(:k, [1]) { [1] } },
      proc { invariant(:Missing) },
      proc { invariant("") { true } },
      proc { invariant("Rule") { true } },
      proc { invariant(:Typo, whne: true) { true } },
      proc { observe },
      proc do
        observe { 1 }
        observe { 2 }
      end
    ].each do |bad|
      assert_raises(ArgumentError) do
        SpecHike.verify(:bad) do
          domain :n, [1]
          invariant(:Rule) { raise "evaluated before validation" }
          instance_exec(&bad)
        end
      end
    end
  end
end
