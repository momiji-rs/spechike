# frozen_string_literal: true

require_relative "test_helper"
require "pathname"

class ReplayTest < Minitest::Test
  FIXTURE = Pathname(__dir__).join("../examples/oversell.json")

  def test_replays_a_path_without_running_tlc
    stock = 1
    actual = SpecHike.replay(FIXTURE) do |r|
      r.action(:Buy) { stock -= 1 }
      r.observe(:stock) { stock }
    end

    assert_equal SpecHike::Trace.load(FIXTURE), actual
  end

  def test_real_counterexample_drives_a_ruby_implementation
    dir = FIXTURE.dirname
    result = SpecHike.check(dir.join("Stock.tla"), config: dir.join("unsafe.cfg"))
    trace = result.trace(:stock, sets: [:orders])
    orders = []
    stock = 1
    actual = SpecHike.replay(trace) do |r|
      r.action("Buy") do |i:|
        orders.unshift(i)
        stock -= 1
      end
      r.observe(:orders, set: true) { orders }
      r.observe("stock") { stock }
    end

    assert_equal [1, 2], orders.sort
    assert_equal trace, actual
    assert_equal [1, 2], actual.last.fetch("orders")
  end

  def test_dispatches_different_actions_in_order_and_observes_nil
    owner = nil
    trace = [
      { action: "Reserve", context: { id: 8 }, owner: 8 },
      { action: "Release", owner: nil }
    ]
    events = SpecHike.replay(trace) do |r|
      r.action(:Reserve) { |id: 0| owner = id }
      r.action(:Release) { owner = nil }
      r.observe(:owner) { owner }
    end
    assert_equal [8, nil], events.map { |event| event.fetch("owner") }
  end

  def test_first_divergence_stops_before_another_action
    purchases = 0
    error = assert_raises(SpecHike::StateMismatch) do
      SpecHike.replay(FIXTURE.to_s) do |r|
        r.action(:Buy) { purchases += 1 }
        r.observe(:stock) { 1 }
      end
    end
    assert_equal 1, purchases
    assert_equal [1, "Buy", "stock", 0, 1], [error.step, error.action, error.field, error.expected, error.actual]
    assert_equal "step 1 Buy stock expected 0, got 1", error.message
  end

  def test_shared_nested_values_cannot_hide_a_mismatch
    shared = { id: 1 }
    error = assert_raises(SpecHike::StateMismatch) do
      SpecHike.replay([{ action: "Read", first: [{ id: 2 }], second: 2 }]) do |r|
        r.action(:Read) {}
        r.observe(:first, set: true) { [shared] }
        r.observe(:second) { shared[:id] = 2 }
      end
    end

    assert_equal "first", error.field
    assert_equal [{ "id" => 1 }], error.actual
  end

  def test_context_is_an_input_snapshot
    fixture = [{ action: "Add", context: { items: [2] }, count: 2 }]
    count = nil
    actual = SpecHike.replay(fixture) do |r|
      r.action(:Add) { |**args| count = args.fetch(:items).pop }
      r.observe(:count) { count }
    end
    assert_equal [2], fixture.first[:context][:items]
    assert_equal [2], actual.first.fetch("context").fetch("items")
  end

  def test_preflight_checks_every_step_before_any_handler_runs
    valid = { action: "Buy", context: { i: 1 }, stock: 0 }
    [
      [valid.merge(action: "system"), /no handler/],
      [valid.merge(context: nil), /context object/],
      [valid.merge(context: {}), /missing keywords.*i/],
      [valid.merge(context: { i: 1, x: 2 }), /unexpected keywords.*x/],
      [valid.merge(orders: []), /fields.*orders/],
      [valid.except(:stock), /observing.*stock/]
    ].each do |event, reason|
      calls = []
      error = assert_raises(SpecHike::Error) do
        SpecHike.replay([valid, event]) do |r|
          r.action(:Buy) { |i:| calls << i }
          r.observe(:stock) { 0 }
        end
      end
      assert_empty calls
      assert_match(/step 2/, error.message)
      assert_match reason, error.message
    end
  end

  def test_rejects_vacuous_replays
    assert_raises(ArgumentError) { SpecHike.replay([]) }
    assert_raises(SpecHike::Error) { SpecHike.replay([]) {} }
    assert_raises(SpecHike::Error) { SpecHike.replay(FIXTURE) { |r| r.action(:Buy) {} } }
    assert_raises(SpecHike::Error) { SpecHike.replay(nil) {} }
  end

  def test_rejects_invalid_registrations
    assert_raises(ArgumentError) { SpecHike.replay(FIXTURE) { |r| r.action(:Buy) } }
    assert_raises(ArgumentError) { SpecHike.replay(FIXTURE) { |r| r.action(:Buy) { |id| id } } }
    assert_raises(ArgumentError) do
      SpecHike.replay(FIXTURE) do |r|
        r.action(:Buy) {}
        r.action("Buy") {}
      end
    end
  end

  def test_application_errors_pass_through
    error = assert_raises(IOError) do
      SpecHike.replay(FIXTURE) do |r|
        r.action(:Buy) { raise IOError, "storage failed" }
        r.observe(:stock) { flunk "observed after failed action" }
      end
    end
    assert_equal "storage failed", error.message
  end
end
