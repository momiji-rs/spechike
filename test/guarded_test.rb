# frozen_string_literal: true

require_relative "test_helper"

class GuardedTest < Minitest::Test
  def test_mixed_assertions_and_lazy_evaluation
    seen = []
    result = SpecHike.exhaustive(n: -2..2) do |n:|
      {
        Integer: n.is_a?(Integer),
        Positive: SpecHike.when(n.positive?) do
          seen << n
          2 / n > 0
        end,
        "Zero" => SpecHike.when(n.zero?) { n == 0 }
      }
    end
    assert_equal [1, 2], seen
    assert_equal({ "Integer" => 5, "Positive" => 2, "Zero" => 1 }, result.applicable)
    assert result.invariant_covered?(:Zero)
    assert_same result, result.verify!
    assert_raises(FrozenError) { result.applicable.clear }
  end

  def test_empty_applicability_is_a_failure_even_after_a_complete_search
    result = SpecHike.exhaustive(n: 1..20) do |n:|
      { Low: SpecHike.when(n < 1) { flunk }, High: SpecHike.when(n > 20) { flunk } }
    end
    refute result.passed?
    assert result.uncovered?
    refute result.violated?
    refute result.invariant_covered?("Low")
    assert_equal 20, result.checked
    assert_equal 0, result.failed_cases
    assert_empty result.violations
    assert_nil result.violation_message
    error = assert_raises(SpecHike::MissingCoverage) { result.verify! }
    assert_same result, error.result
    assert_match(/Low, High.*20 input/, error.message)
    assert_raises(ArgumentError) { result.invariant_covered?(:Typo) }
    assert_raises(ArgumentError) { result.invariant_covered?(1) }
  end

  def test_violations_take_priority_and_preserve_missing_obligations
    result = SpecHike.exhaustive(n: [1, 2, 2]) do |n:|
      { Even: SpecHike.when(n.even?) { false }, Never: SpecHike.when(false) { false }, Other: n == 1 }
    end
    assert_equal 2, result.failed_cases
    assert_equal({ "Even" => 2, "Other" => 2 }, result.violations)
    assert_equal({ n: 2 }, result.counterexamples.fetch("Even"))
    assert_equal ["Never"], result.uncovered_invariants
    assert_equal 2, result.applicable.fetch("Even")
    refute result.uncovered?
    assert_raises(SpecHike::Violation) { result.verify! }
  end

  def test_invalid_guards_results_and_errors_are_not_silently_skipped
    assert_raises(ArgumentError) { SpecHike.when(false) }
    [nil, 0, :ok, "false"].each do |value|
      assert_raises(ArgumentError) { SpecHike.when(value) { true } }
      assert_raises(ArgumentError) { SpecHike.when(true) { value } }
    end
    assert_raises(ZeroDivisionError) { SpecHike.when(true) { 1 / 0 } }
  end

  def test_all_guard_and_verdict_combinations_on_a_four_element_domain
    16.times do |guards|
      16.times do |claims|
        result = SpecHike.exhaustive(i: 0...4) do |i:|
          { Rule: SpecHike.when(guards[i] == 1) { claims[i] == 1 } }
        end
        assert_equal guards.digits(2).sum, result.applicable.fetch("Rule")
        assert_equal (guards & ~claims).digits(2).sum, result.failed_cases
        assert_equal guards.zero?, result.uncovered?
        assert_equal !guards.zero? && (guards & claims) == guards, result.passed?
      end
    end
  end
end
