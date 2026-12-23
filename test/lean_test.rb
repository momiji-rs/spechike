# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"

class LeanTest < Minitest::Test
  def test_expression_matches_ruby_integer_semantics
    function = SpecHike::Lean.function(:a, :b, body: "(a < b && b != 2) || a == 3 ? -(a + 1_000) : a - b")
    values = [-(10**30), *(-4..4), 10**30]
    values.product(values).each do |a, b|
      expected = (a < b && b != 2) || a == 3 ? -(a + 1_000) : a - b
      assert_equal expected, function.call(a, b)
    end
  end

  def test_checks_names_and_call_shape
    [[], [:result], [:a, :a], ["n"], [:"a b"]].each do |names|
      assert_raises(ArgumentError) { SpecHike::Lean.function(*names, body: "1") }
    end
    function = SpecHike::Lean.function(:n, body: "n")
    [[], [1, 2], [1.0], [nil]].each do |inputs|
      assert_raises(ArgumentError) { function.call(*inputs) }
    end
  end

  def test_rejects_non_integer_ambiguous_or_unsupported_expressions
    ["", "n +", "n / 2", "n.abs", "n * n", "m", "result", "012", "n; 1", "raise", "n > 0",
     "n ? 1 : 0", "n < 0 ? 0 : false", "n == true ? 1 : 2", "n = 1", "n(1)"].each do |body|
      assert_raises(ArgumentError, body) { SpecHike::Lean.function(:n, body: body) }
    end
  end
end
