# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"

class RSpecTest < Minitest::Test
  include RSpec::Matchers

  def setup
    @passed = SpecHike::Result.new(:passed, 3, nil, [], [])
    before = { "stock" => 0 }
    after = { "stock" => -1 }
    step = SpecHike::Step.new("Buy", { "i" => 2 }, before, after)
    @failed = SpecHike::Result.new(:violated, 3, "Nonnegative", [before, after], [step])
  end

  def mismatch(&block)
    assert_raises(RSpec::Expectations::ExpectationNotMetError, &block).message
  end

  def test_verification
    expect(@passed).to pass_verification
    assert_equal "Nonnegative violated (Buy)", mismatch { expect(@failed).to pass_verification }
    assert_match(/verification passed/, mismatch { expect(@passed).to violate_invariant("Nonnegative") })
    assert_match(/got Nonnegative/, mismatch { expect(@failed).to violate_invariant("Conserved") })
    expect(@failed).to violate_invariant("Nonnegative")
  end

  def test_traces
    events = @failed.steps.map do |step|
      { action: step.name, stock: step.after.fetch("stock") }
    end
    message = mismatch { expect(events).to match_trace([{ action: "Buy", stock: 0 }]) }
    assert_equal "step 1 Buy stock expected 0, got -1", message
  end

  def test_detects_state_divergence_even_when_actions_match
    expected = [
      SpecHike::Trace.event("Buy(1)", orders: [1]),
      SpecHike::Trace.event("Buy(2)", orders: [1, 2])
    ]
    actual = expected.dup
    actual[1] = SpecHike::Trace.event("Buy(2)", orders: [1])
    message = mismatch { expect(actual).to match_trace(expected) }
    assert_equal "step 2 Buy(2) orders expected [1, 2], got [1]", message
  end

  def test_initial_violation
    result = SpecHike::Result.new(:violated, 1, "Nonnegative", [{ "stock" => -1 }], [])
    expect(result).to violate_invariant("Nonnegative")
    expect(result.steps).to match_trace([])
    assert_match(/initial state/, mismatch { expect(result).to pass_verification })
    assert_match(/unexpected/, mismatch { expect(@failed.steps).to match_trace([]) })
  end

  def test_observations
    expect(["Buy"]).to match_trace(["Buy"])
    assert_match(/step 2 missing/, mismatch { expect(["Buy"]).to match_trace(%w[Buy Buy]) })
    assert_match(/step 2 unexpected/, mismatch { expect(%w[Buy Buy]).to match_trace(["Buy"]) })
    assert_match(/step 1 expected "Buy"/, mismatch { expect(["Sell"]).to match_trace(["Buy"]) })
    assert_raises(ArgumentError) { expect([]).to match_trace(nil) }
  end

  def test_json_keys_and_missing_values
    expected = [{ "action" => "Buy", "stock" => nil }]
    actual = [{ "action" => "Buy" }]
    assert_match(/Buy stock expected nil, got :missing/, mismatch { expect(actual).to match_trace(expected) })
    assert_match(/Buy stock expected :missing, got nil/, mismatch { expect(expected).to match_trace(actual) })
  end
end
