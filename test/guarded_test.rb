# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"

class GuardedTest < Minitest::Test
  include RSpec::Matchers

  def test_legacy_constructors_do_not_invent_applicability
    result = SpecHike::ExhaustiveResult.new(1, 0, {}, {})
    assert result.passed?
    assert_empty result.applicable
    assert_raises(ArgumentError) { result.invariant_covered?(:Unknown) }
    assert_equal result, SpecHike::ExhaustiveResult.new(checked: 1, failed_cases: 0, violations: {}, counterexamples: {})
    guarded = SpecHike.exhaustive(n: [1]) { { Never: SpecHike.when(false) { false } } }
    assert Marshal.load(Marshal.dump(guarded)).uncovered?
  end

  def test_unmarshaled_results_preserve_immutable_evidence
    result = SpecHike.exhaustive(n: [1]) { { Absent: SpecHike.when(false) { true } } }
    copy = Marshal.load(Marshal.dump(result))
    assert_raises(FrozenError) { copy.applicable["Absent"] = 1 }
    assert_raises(FrozenError) { copy.applicable.clear }
    assert_raises(SpecHike::MissingCoverage) { copy.verify! }
    failed = SpecHike.exhaustive(n: [[1]]) { { Valid: false } }
    payload = [failed, failed.counterexamples]
    restored, shared = Marshal.load(Marshal.dump(payload))
    assert_equal failed, restored
    assert_raises(FrozenError) { restored.violations.clear }
    assert_raises(FrozenError) { restored.counterexamples.fetch("Valid").fetch(:n).clear }
    refute shared.frozen?
  end

  def test_rspec_distinguishes_applicability_from_success
    result = SpecHike.exhaustive(i: 1..3) do |i:|
      { Zero: SpecHike.when(i.zero?) { true }, All: true }
    end
    expect(result).to cover_invariant(:All)
    expect(result).not_to cover_invariant("Zero")
    failure = RSpec::Expectations::ExpectationNotMetError
    assert_match(/Zero.*3 input/, assert_raises(failure) { expect(result).to cover_invariant(:Zero) }.message)
    assert_match(/All.*3 input/, assert_raises(failure) { expect(result).not_to cover_invariant(:All) }.message)
    assert_match(/Uncovered/, assert_raises(failure) { expect(result).to pass_verification }.message)
    assert_raises(ArgumentError) { expect(result).not_to cover_invariant(:Typo) }
  end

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
