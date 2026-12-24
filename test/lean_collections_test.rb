# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"

class LeanCollectionsTest < Minitest::Test
  def self.order(lines)
    lines.map { |cents| cents * 2 }.sum
  end

  def model(body)
    SpecHike::Lean.function(:xs, types: { xs: [Integer] }, body: body)
  end

  def test_array_models_preserve_duplicates_order_large_and_empty_inputs
    order = SpecHike::Lean.from_method(self.class.method(:order), lines: [Integer])
    filtered = model("xs.select { |x| x > 0 }.map { |x| x - 1 }")
    counted = model("xs.count { |x| x >= 0 }")
    0.upto(4) do |length|
      [-(10**30), -1, 0, 2].repeated_permutation(length) do |lines|
        assert_equal self.class.order(lines), order.call(lines)
        assert_equal lines.select(&:positive?).map { |x| x - 1 }, filtered.call(lines)
        assert_equal lines.count { |x| x >= 0 }, counted.call(lines)
      end
    end
    assert_equal [3, 4], model("[xs.sum, xs.size]").call([0, 1, 1, 1])
    assert_equal [], model("[]").call([])
    assert_equal 1, model("xs.select do |x| x == 0 end.count").call([-1, 0])
  end

  def test_array_validation_cannot_be_overridden_by_the_input
    spoof = [1]
    def spoof.sum = 0
    def spoof.singleton_methods(*) = []
    def spoof.singleton_class = Array
    def spoof.instance_of?(*) = true

    hidden = [1]
    class << hidden
      private

      def sum = 0
    end
    extension = Module.new do
      private

      def map(*) = []
    end
    subclass = Class.new(Array) do
      def instance_of?(*) = true
      def sum = 0
    end
    undefined = [1]
    undefined.singleton_class.undef_method(:sum)

    f = model("xs.sum")
    [spoof, hidden, [1].extend(extension), subclass.new([1]), undefined].each do |input|
      assert_raises(ArgumentError) { f.call(input) }
      assert_raises(ArgumentError) { f.prove("result == 1", given: "xs == [1]", witness: [input], lean: "/missing") }
    end
    assert_equal 1, f.call([1].freeze)
    assert_equal 0, f.call([])
  end

  def test_rejects_custom_witness_containers
    witness = [[1]]
    def witness.fetch(*) = [0]
    def witness.singleton_methods(*) = []
    assert_raises(ArgumentError) do
      model("xs.sum").prove("result == 0", given: "xs.sum == 0", witness: witness, lean: "/missing")
    end
  end

  def test_rejects_mixed_types_non_total_min_and_impure_blocks
    ["xs.min", "xs.max", "xs.first", "[1, true]", "xs + xs", "xs.count { |x| x }",
     "xs.map { |x| x == 0 }", "xs.map { |x| x; x }", "xs.map { |xs| xs }", "xs.map { 0 }",
     "xs.map { |a, b| a }", "xs.map(&:abs)", "xs.sum(1)", "xs.select { |x| x }.sum"].each do |body|
      assert_raises(ArgumentError, body) { model(body) }
    end
    custom = [1]
    def custom.sum = 0
    [custom, Class.new(Array).new, [nil], [false], [[1]], [0.1], 0].each do |value|
      assert_raises(ArgumentError) { model("xs.sum").call(value) }
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_proves_order_total_by_list_induction
      order = SpecHike::Lean.from_method(self.class.method(:order), lines: [Integer])
      proof = order.prove("result == lines.sum * 2").verify!
      assert_includes proof.source, "induction x0"
      refute order.prove("result == lines.sum").proved?
      assert model("xs.select { |x| x > 0 }.sum").prove("result >= 0").verify!
      assert model("xs.count { |x| x > 0 }").prove("result <= xs.length").verify!
      assert model("xs.map { |x| x }").prove("result == xs").verify!
      assert model("xs.sum").prove("result == 0", given: "xs == []", witness: [[]]).verify!
      refute model("xs.sum").prove("result > 0", given: "xs == []", witness: [[]]).proved?
    end

    def test_each_executed_element_must_be_safe
      unsafe = model("xs.map { |x| 1 / x }.sum")
      proof = unsafe.prove("result == xs.map { |n| 1 / n }.sum")
      refute proof.proved?
      assert_includes proof.source, "∀ x1 ∈ x0"
      assert_raises(ZeroDivisionError) { unsafe.call([1, 0, -1]) }
      safe = model("xs.map { |x| x == 0 ? 0 : 1 / x }.sum")
      assert safe.prove("result == xs.map { |n| n == 0 ? 0 : 1 / n }.sum").verify!
    end
  end
end
