# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"

class LeanMethodTest < Minitest::Test
  class Inventory
    def remaining(stock, demand)
      difference = stock - demand
      if difference < 0
        0
      else
        difference
      end
    end

    def total(stock, demand) = stock + demand

    def self.allowed(stock, demand:, active:)
      available = stock >= demand
      active && available
    end

    def self.clamp(x); if x < 0 then; 0; else; x; end; end
    def self.empty_branch(x); if x < 0; 0; else; end; end
    def self.side_effect(x); if x < 0; puts(x); 0; else; x; end; end

    def self.increment(x); x + 1; end
    def self.double(x); y = x + x; y; end
    def self.empty(x); end
    def self.impure(x); puts(x); x; end

    def state(x) = @value + x
    def dispatch(x) = compute(x)
    def optional(x = 1) = x
    def rest(*x) = x
    def destructured((x, y)) = x + y
    def unused(x) = (raise unless x)
    def change(x)
      x = x + 1
      x
    end

    def rescued(x)
      x
    rescue StandardError
      0
    end

    alias other remaining
    define_method(:dynamic) { |x| x }
    private def hidden(x) = x
  end

  def remaining
    SpecHike::Lean.from_method(Inventory, :remaining, demand: Integer, stock: Integer)
  end

  def allowed
    SpecHike::Lean.from_method(Inventory.method(:allowed), stock: Integer, active: :boolean, demand: Integer)
  end

  def test_semicolon_separators_preserve_locals_and_reject_empty_or_impure_bodies
    %i[increment double].each do |name|
      target = Inventory.method(name)
      assert_equal target.call(3), SpecHike::Lean.from_method(target, x: Integer).call(3)
    end
    %i[empty impure].each do |name|
      assert_raises(ArgumentError) { SpecHike::Lean.from_method(Inventory.method(name), x: Integer) }
    end
  end

  def test_semicolon_conditionals_require_one_expression_per_branch
    f = SpecHike::Lean.from_method(Inventory.method(:clamp), x: Integer)
    [-1, 0, 7].each { |x| assert_equal Inventory.clamp(x), f.call(x) }
    %i[empty_branch side_effect].each do |name|
      assert_raises(ArgumentError) { SpecHike::Lean.from_method(Inventory.method(name), x: Integer) }
    end
  end

  def test_method_models_match_real_calls_in_signature_order
    instance = Inventory.new
    stock_left = remaining
    permitted = allowed
    [-10**30, -1, 0, 1, 10**30].repeated_permutation(2) do |stock, demand|
      assert_equal instance.remaining(stock, demand), stock_left.call(stock, demand)
      [true, false].each do |active|
        assert_equal Inventory.allowed(stock, active: active, demand: demand), permitted.call(stock, demand, active)
      end
    end
  end

  def test_rejects_non_pure_unsupported_and_ambiguous_sources
    %i[state dispatch optional rest destructured unused change rescued other dynamic].each do |name|
      assert_raises(ArgumentError, name.to_s) { SpecHike::Lean.from_method(Inventory, name, x: Integer) }
    end
    [Integer.instance_method(:+), :remaining, nil].each do |target|
      assert_raises(ArgumentError) { SpecHike::Lean.from_method(target) }
    end
    assert_raises(SpecHike::Error) { SpecHike::Lean.from_method(Inventory, :hidden, x: Integer) }
    assert_raises(ArgumentError) { SpecHike::Lean.from_method(Inventory, :remaining, stock: Integer) }
  end

  def test_inherited_methods_are_bound_to_the_requested_lookup_class
    child = Class.new(Inventory)
    types = { stock: Integer, demand: Integer }
    target = child.instance_method(:remaining)
    assert_raises(ArgumentError) { SpecHike::Lean.from_method(target, **types) }
    f = SpecHike::Lean.from_method(child, :remaining, **types)
    assert_equal 2, f.call(3, 1)
    child.define_method(:remaining) { |stock, demand| stock + demand }
    assert_equal 4, child.new.remaining(3, 1)
    assert_raises(SpecHike::Error) { f.call(3, 1) }
    assert_raises(SpecHike::Error) { f.prove("result >= 0") }
    assert_equal 2, remaining.call(3, 1)
  end

  def test_bound_method_replacement_cannot_hide_behind_receiver_reflection
    receiver = Inventory.new
    original = receiver.method(:remaining)
    f = SpecHike::Lean.from_method(original, stock: Integer, demand: Integer)
    receiver.define_singleton_method(:public_method) { |_| original }
    assert_equal 2, f.call(3, 1)
    receiver.define_singleton_method(:remaining) { |stock, demand| stock + demand }
    assert_equal 4, receiver.remaining(3, 1)
    assert_raises(SpecHike::Error) { f.call(3, 1) }
    assert_raises(SpecHike::Error) { f.prove("result >= 0") }
    assert_raises(SpecHike::Error) { SpecHike::Lean.from_method(original, stock: Integer, demand: Integer) }
  end

  def test_initial_lookup_cannot_redirect_an_instance_method
    child = Class.new(Inventory)
    other = child.instance_method(:total)
    def other.==(_) = true
    child.define_singleton_method(:instance_method) { |_| other }
    child.define_singleton_method(:public_instance_method) { |_| other }
    name = +"remaining"
    def name.to_sym = :total
    types = { stock: Integer, demand: Integer }
    assert_equal 4, other.bind_call(child.new, 3, 1)
    assert_equal 2, SpecHike::Lean.from_method(child, name, **types).call(3, 1)
    assert_raises(SpecHike::Error) { SpecHike::Lean.from_method(child, :missing, **types) }
    assert_raises(SpecHike::Error) { SpecHike::Lean.from_method(child, :hidden, x: Integer) }
  end

  def test_instance_method_replacement_cannot_hide_behind_class_reflection
    child = Class.new(Inventory)
    original = child.instance_method(:remaining)
    child.define_singleton_method(:instance_method) { |_| original }
    child.define_singleton_method(:public_instance_method) { |_| original }
    f = SpecHike::Lean.from_method(child, :remaining, stock: Integer, demand: Integer)
    assert_equal 2, f.call(3, 1)
    child.define_method(:remaining) { |stock, demand| stock + demand }
    assert_equal 4, child.new.remaining(3, 1)
    assert_raises(SpecHike::Error) { f.call(3, 1) }
    assert_raises(SpecHike::Error) { f.prove("result >= 0") }
    assert_raises(ArgumentError) { SpecHike::Lean.from_method(child, :remaining, stock: Integer, demand: Integer) }
  end

  def test_public_lookup_rejects_a_method_after_visibility_changes
    child = Class.new(Inventory)
    original = child.instance_method(:remaining)
    f = SpecHike::Lean.from_method(child, :remaining, stock: Integer, demand: Integer)
    child.define_singleton_method(:public_instance_method) { |_| original }
    child.send(:private, :remaining)
    assert_raises(SpecHike::Error) { f.call(3, 1) }
  end

  def test_rejects_stale_disk_source_refinements_and_method_replacement
    Dir.mktmpdir do |directory|
      file = File.join(directory, "model.rb")
      text = "class SampleHike\n  def self.f(x) = x + 1\nend\n"
      File.write(file, text)
      load file
      f = SpecHike::Lean.from_method(SampleHike.method(:f), x: Integer)
      File.write(file, text.sub("+", "-"))
      assert_raises(ArgumentError) { f.prove("result == x - 1") }
      File.write(file, text + "using Example\n")
      assert_raises(ArgumentError) { f.call(1) }
      File.write(file, text)
      File.delete(file)
      assert_raises(ArgumentError) { f.call(1) }
      assert_raises(ArgumentError) { SpecHike::Lean.from_method(SampleHike.method(:f), x: Integer) }
      File.write(file, text)
      assert_equal 2, f.call(1)
      SampleHike.singleton_class.remove_method(:f)
      SampleHike.define_singleton_method(:f) { |x| x - 1 }
      assert_raises(SpecHike::Error) { f.prove("result == x + 1") }
    ensure
      Object.send(:remove_const, :SampleHike) if defined?(SampleHike)
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_semicolon_conditional_proof_and_counterclaim
      f = SpecHike::Lean.from_method(Inventory.method(:clamp), x: Integer)
      assert f.prove("result >= 0").proved?
      refute f.prove("result > 0").proved?
    end

    def test_method_proofs_and_counterclaims
      proof = remaining.prove("result >= 0").verify!
      assert_equal "remaining", proof.scope[:ruby][:method]
      assert_equal 64, proof.scope[:ruby][:source_sha256].size
      refute remaining.prove("result > 0").proved?
      assert allowed.prove("!result || active").verify!
      refute allowed.prove("result == active").proved?
    end
  end
end
