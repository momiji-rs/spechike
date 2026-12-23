# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"
require "open3"

class LeanMoneyTest < Minitest::Test
  def self.refund(paid, requested)
    refund = [[requested, paid].min, 0].max
    paid - refund
  end

  def self.split(cents, shares)
    shares == 0 ? 0 : cents / shares
  end

  def self.per_unit(cents, quantity)
    net = cents - 1
    quantity == 0 ? 0 : net / quantity
  end

  def self.discarded(cents, quantity)
    _unused = cents / quantity
    cents
  end

  def test_all_signs_and_rounding_boundaries
    lines = ["import Std"]
    [:/, :%, :*].each do |op|
      f = SpecHike::Lean.function(:a, :b, body: "a #{op} b")
      [-(10**30), -7, -1, 0, 1, 7, 10**30].product([-3, -1, 1, 3]).each do |a, b|
        expected = a.public_send(op, b)
        assert_equal expected, f.call(a, b)
        lines << "example : (let x0 : Int := #{a}; let x1 : Int := #{b}; #{f.expression.source}) = #{expected} := by decide"
      end
    end
    if ENV["SPECHIKE_TEST_LEAN"] == "1"
      log, status = Open3.capture2e("lean", "-j1", "--stdin", stdin_data: lines.join("\n"))
      assert status.success?, log
    end
  end

  def test_short_circuiting_and_zero_division
    { "b != 0 && a / b > 0" => false, "b == 0 || a % b > 0" => true, "b == 0 ? a.abs : a / b" => 5 }.each do |body, expected|
      assert_equal expected, SpecHike::Lean.function(:a, :b, body: body).call(-5, 0)
    end
    assert_raises(ZeroDivisionError) { SpecHike::Lean.function(:n, body: "1 / n").call(0) }
    assert_equal 3, SpecHike::Lean.from_method(self.class.method(:refund), paid: Integer, requested: Integer).call(5, 2)
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_guard_body_and_conclusion_are_separate_obligations
      division = SpecHike::Lean.function(:a, :b, body: "a / b")
      refute division.prove("result == a / b").proved?
      proof = division.prove("result == a / b", given: "b != 0", witness: [1, -1]).verify!
      assert_equal({ body: 1, guard: 0, claim: 1 }, proof.scope[:obligations])
      identity = SpecHike::Lean.function(:a, :b, body: "a")
      refute identity.prove("result == a", given: "a / b >= 0", witness: [1, 1]).proved?
      refute identity.prove("result == a && a % b == a % b").proved?
      assert identity.prove("result == a", given: "b != 0 && a / b >= 0", witness: [1, 1]).verify!
      assert identity.prove("b == 0 || result / b == a / b").verify!
    end

    def test_unused_bindings_do_not_hide_executed_divisions
      per_unit = SpecHike::Lean.from_method(self.class.method(:per_unit), cents: Integer, quantity: Integer)
      assert per_unit.prove("quantity != 0 || result == 0").verify!
      discarded = SpecHike::Lean.from_method(self.class.method(:discarded), cents: Integer, quantity: Integer)
      assert_raises(ZeroDivisionError) { discarded.call(10, 0) }
      refute discarded.prove("result == cents").proved?
      assert discarded.prove("result == cents", given: "quantity > 0", witness: [0, 1]).verify!
    end

    def test_refunds_and_discount_remainders
      refund = SpecHike::Lean.from_method(self.class.method(:refund), paid: Integer, requested: Integer)
      assert refund.prove("result >= 0 && result <= paid", given: "paid >= 0", witness: [0, 0]).verify!
      assert refund.prove("result + requested == paid", given: "paid >= requested && requested >= 0", witness: [1, 1]).verify!
      refute refund.prove("result + requested == paid").proved?
      split = SpecHike::Lean.from_method(self.class.method(:split), cents: Integer, shares: Integer)
      assert split.prove("shares != 0 || result == 0").verify!
      half = SpecHike::Lean.function(:cents, body: "cents / 2")
      assert half.prove("result * 2 + cents % 2 == cents").verify!
      refute half.prove("result * 2 == cents").proved?
      assert SpecHike::Lean.function(:a, body: "a.abs").prove("result >= 0").verify!
    end
  end
end
