# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"
require "spechike/lean/expectation"

class LeanExpectationTest < Minitest::Test
  class Calculator
    def self.answer = 42
    def self.other_answer = 0
    def answer = 42
    def difference(a, b) = a - b
    def self.add(a, b) = a + b
    def self.increment(n:) = n + 1
    def self.options(claim, on, types, lean, timeout, given, witness)
      claim + on + types + lean + timeout + given + witness
    end
  end

  class Group
    extend SpecHike::Examples

    def self.it(_name, &block) = new.instance_exec(&block)
    def described_class = Calculator
  end

  def read(&block)
    SpecHike::Lean::Expectation.read(block, Calculator.instance_method(:difference), "subject")
  end

  def test_no_argument_calls_require_the_right_method_and_an_empty_block_signature
    f = SpecHike::Lean.from_method(Calculator.method(:answer))
    assert_equal 42, f.call
    assert_raises(ArgumentError) { f.call(1) }
    target = Calculator.instance_method(:answer)
    parse = ->(&block) { SpecHike::Lean::Expectation.read(block, target, "subject") }
    assert_equal "result == 42", parse.call { expect(subject.answer).to eq(42) }
    assert_equal "result == 42", parse.call { || expect(subject.answer()).to eq(42) }
    assert_raises(ArgumentError) { parse.call { |x| expect(subject.answer).to eq(42) } }
    assert_raises(ArgumentError) { parse.call { expect(subject.answer(1)).to eq(42) } }
    assert_raises(ArgumentError) { parse.call { expect(subject.other).to eq(42) } }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference).to eq(0) } }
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

  def test_signed_integer_and_boolean_operands
    assert_equal "result == -1", read { |a, b| expect(subject.difference(a, b)).to eq(-1) }
    assert_equal "result == true", read { |a, b| expect(subject.difference(a, b)).to eq(true) }
    assert_equal "result == false", read { |a, b| expect(subject.difference(a, b)).to eq(false) }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference(a, b)).to eq(nil) } }
    assert_raises(ArgumentError) { read { |a, b| expect(subject.difference(a, b)).to eq(-1.0) } }
  end

  def test_ambiguous_examples_and_missing_keyword_dispatch
    assert_raises(ArgumentError) { Group.prove(:difference) }
    assert_raises(ArgumentError) { Group.prove(:difference, claim: "result == 0") { flunk } }
    assert_raises(ArgumentError) { Group.prove(:add, claim: "result == 0", on: :unknown) }
    assert_raises(ArgumentError) do
      Group.prove(:increment, on: :class, n: Integer) { |n| expect(described_class.increment(n)).to eq(n + 1) }
    end
  end

  def test_prover_configuration_is_forwarded
    error = assert_raises(SpecHike::Error) do
      Group.prove(:increment, on: :class, n: Integer, claim: "result == n + 1", lean: "/missing/custom-lean")
    end
    assert_includes error.message, "/missing/custom-lean"
    error = assert_raises(ArgumentError) do
      Group.prove(:difference, types: { a: Integer }, b: Integer, timeout: 0) do |a, b|
        expect(subject.difference(a, b)).to eq(a - b)
      end
    end
    assert_match(/positive timeout/, error.message)
  end

  def test_invalid_or_duplicate_types_are_rejected
    assert_raises(ArgumentError) { Group.prove(:increment, on: :class, types: nil, claim: "result == n + 1") }
    assert_raises(ArgumentError) do
      Group.prove(:increment, on: :class, types: { n: Integer }, n: :boolean, claim: "result == n + 1")
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_method_parameters_can_share_names_with_proof_options
      types = %i[claim on types lean timeout given witness].to_h { |name| [name, Integer] }
      proof = Group.prove(:options, types: types, on: :class, timeout: 10, lean: "lean",
                          given: "given >= 0", witness: [0] * 7,
                          claim: "result == claim + on + types + lean + timeout + given + witness")
      assert proof.proved?
    end

    def test_constant_method_proofs
      assert Group.prove(:answer, on: :class) { expect(described_class.answer()).to eq(42) }.proved?
      assert_raises(SpecHike::ProofFailure) { Group.prove(:answer) { expect(subject.answer).to eq(41) } }
    end

    def test_rspec_uses_native_lookup_for_class_and_instance_methods
      child = Class.new(Calculator)
      group = Class.new(Group) { define_method(:described_class) { child } }
      child.define_singleton_method(:public_method) { |_| raise "unexpected public_method" }
      child.define_singleton_method(:public_instance_method) { |_| raise "unexpected public_instance_method" }
      assert group.prove(:answer, on: :class) { expect(described_class.answer).to eq(42) }.proved?
      assert group.prove(:answer) { expect(subject.answer).to eq(42) }.proved?
    end

    def test_explicit_claim_is_bound_to_the_requested_class_method
      child = Class.new(Calculator)
      group = Class.new(Group) { define_method(:described_class) { child } }
      child.define_singleton_method(:public_method) { |_| method(:other_answer) }
      assert_equal 0, child.public_method(:answer).call
      assert_raises(SpecHike::ProofFailure) { group.prove(:answer, on: :class, claim: "result == 0") }
      proof = group.prove(:answer, on: :class, claim: "result == 42")
      assert proof.proved?
      assert_equal "answer", proof.scope.fetch(:ruby).fetch(:method)
    end

    def test_inherited_proof_keeps_the_described_class
      child = Class.new(Calculator)
      group = Class.new(Group) { define_method(:described_class) { child } }
      proof = group.prove(:difference, a: Integer, b: Integer, claim: "result == a - b")
      assert_equal child.to_s, proof.scope[:ruby][:lookup_class]
      assert_equal Calculator.to_s, proof.scope[:ruby][:owner]
    end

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
