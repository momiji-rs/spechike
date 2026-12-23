# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"
require "spechike/lean/expectation"

class LeanExpectationTest < Minitest::Test
  class Calculator
    def difference(a, b) = a - b
    def self.add(a, b) = a + b
    def self.increment(n:) = n + 1
  end

  class Group
    extend SpecHike::Examples

    def self.it(_name, &block) = new.instance_exec(&block)
    def described_class = Calculator
  end

  def read(&block)
    SpecHike::Lean::Expectation.read(block, Calculator.instance_method(:difference), "subject")
  end

  def test_one_literal_expectation
    assert_equal "result >= 0", read { |a, b| expect(subject.difference(a, b)).to be >= 0 }
    assert_equal "result == (a - b)", read { |a, b| expect(subject.difference(a, b)).to eq(a - b) }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference(a, b)).to be_zero } }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference(a, b)).to eq(arbitrary) } }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference(a, a)).to eq(0) } }
    assert_raises(ArgumentError) { read { |a| raise } }
    assert_raises(ArgumentError) { read { |a, b| raise } }
  end

  def test_ambiguous_examples_and_missing_keyword_dispatch
    assert_raises(ArgumentError) { Group.prove(:difference) }
    assert_raises(ArgumentError) { Group.prove(:difference, claim: "result == 0") { flunk } }
    assert_raises(ArgumentError) { Group.prove(:add, claim: "result == 0", on: :unknown) }
    assert_raises(ArgumentError) do
      Group.prove(:increment, on: :class, n: Integer) { |n| expect(described_class.increment(n)).to eq(n + 1) }
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_example_execution_propagates_failures
      assert Group.prove(:increment, on: :class, n: Integer, claim: "result == n + 1").proved?
      assert_raises(SpecHike::ProofFailure) do
        Group.prove(:difference, a: Integer, b: Integer) do |a, b|
          expect(subject.difference(a, b)).to be >= 0
        end
      end
      proof = Group.prove(:add, a: Integer, b: Integer, on: :class) do |a, b|
        expect(described_class.add(a, b)).to eq(a + b)
      end
      assert proof.proved?
    end
  end
end
