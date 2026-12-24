# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"

class LeanTypesTest < Minitest::Test
  def test_strict_types_at_construction_and_at_runtime
    [{ x: Float }, { unknown: Integer }, nil].each do |types|
      assert_raises(ArgumentError) { SpecHike::Lean.function(:x, types: types, body: "x") }
    end
    f = SpecHike::Lean.function(:x, types: { x: :boolean }, body: "!x && true || false")
    assert_equal false, f.call(true)
    assert_equal true, f.call(false)
    assert_raises(ArgumentError) { f.call(0) }
    assert_raises(ArgumentError) { f.prove("result + 1 == 0") }
    assert_raises(ArgumentError) { f.prove("result", given: "!x", witness: [nil]) }
    assert_raises(ArgumentError) { SpecHike::Lean.function(:x, body: "x ** 2") }
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_boolean_input_output_and_witness
      f = SpecHike::Lean.function(:x, types: { x: :boolean }, body: "!x")
      assert f.prove("result != x").verify!
      assert f.prove("result", given: "!x", witness: [false]).verify!
      refute f.prove("result == x").proved?
    end
  end
end
