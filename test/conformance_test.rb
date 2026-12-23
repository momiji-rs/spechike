# frozen_string_literal: true

require_relative "test_helper"
require_relative "../examples/stock"
require "spechike/rspec"

class ConformanceTest < Minitest::Test
  include RSpec::Matchers

  class Store
    def initialize(stock = 1)
      @stock = stock
      @orders = []
    end

    def snapshot = { stock: @stock, orders: @orders }

    def enabled_actions
      actions = [[:Idle, {}]]
      [1, 2].each { |id| actions << [:Buy, { i: id }] } if @stock.positive?
      actions.reverse
    end

    def apply(name, context)
      return if name == "Idle"

      @stock -= 1
      @orders << context.fetch("i")
    end
  end

  def setup
    @graph = Stock.check(guard: true, graph: true).graph
  end

  def test_all_edges_and_revisits_against_an_independent_implementation
    report = SpecHike::Report.new
    result = report.conform(:stock, @graph) { Store.new }
    expect(result).to pass_verification
    assert_same result, result.verify!
    assert_nil result.failure_message
    assert_equal 5, result.checked
    assert_equal 5, result.total
    assert report.passed?
    assert_equal 5, report.to_h[:checks]["stock"][:checked]
  end

  def test_mismatch_on_the_second_buyers_self_loop
    faulty = Class.new(Store) do
      def apply(name, context)
        super
        @stock += 1 if name == "Idle" && @orders == [2]
      end
    end
    report = SpecHike::Report.new
    result = report.conform("loop", @graph) { faulty.new }
    refute report.passed?
    assert_equal :state, result.mismatch
    assert_equal %w[Buy Idle], result.steps.map(&:name)
    assert_equal({ "i" => 2 }, result.steps.first.context)
    assert_equal 1, result.actual.fetch("stock")
    assert_equal 0, result.expected.fetch("stock")
    assert_raises(FrozenError) { result.actual["orders"].clear }
    failure = assert_raises(SpecHike::ConformanceMismatch) { result.verify! }
    assert_match(/Buy -> Idle/, failure.message)
    assert_same result, failure.result
  end

  def test_manual_graph_actions_use_the_same_normalization_for_comparison_and_replay
    edges = @graph.transitions.map do |step|
      step.with(name: step.name.to_sym, context: step.context.transform_keys(&:to_sym))
    end
    graph = @graph.with(transitions: edges)
    result = SpecHike.conform(graph) { Store.new }
    assert result.passed?, result.failure_message
    assert_equal 5, result.checked
    assert graph.transitions.all? { |step| step.name.is_a?(Symbol) }
  end

  def test_initial_state_and_incorrect_enabled_actions
    result = SpecHike.conform(@graph) { Store.new(0) }
    assert_match(/initial state/, result.failure_message)
    assert_equal 0, result.checked
    [[], [[:Idle, {}]], [[:Buy, { i: 3 }], [:Idle, {}]]].each do |actions|
      store = Store.new
      store.define_singleton_method(:enabled_actions) { actions }
      mismatch = SpecHike.conform(@graph) { store }
      assert_equal :actions, mismatch.mismatch
      assert_empty mismatch.steps
    end
  end

  def test_terminal_states_multiple_roots_and_budget
    roots = [{ "stock" => 0 }, { "stock" => 1 }]
    isolated = SpecHike::StateGraph.new(roots, roots, [])
    impl = Struct.new(:snapshot, :enabled_actions)
    seen = []
    result = SpecHike.conform(isolated) do |root|
      seen << root
      impl.new(root, [])
    end
    assert result.passed?
    assert_equal roots.to_set, seen.to_set
    assert_raises(SpecHike::Error) { SpecHike.conform(@graph, max_steps: 6) { flunk } }
    assert SpecHike.conform(@graph, max_steps: 7) { Store.new }.passed?
    assert_raises(ArgumentError) { SpecHike.conform(@graph, max_steps: 0) {} }
    assert_raises(ArgumentError) { SpecHike.conform(@graph) }
    assert_raises(ArgumentError) { SpecHike.conform(nil) {} }
    assert_raises(ArgumentError) { SpecHike.conform(isolated.with(initial_states: [])) {} }
    assert_raises(ArgumentError) { SpecHike.conform(isolated.with(initial_states: [roots.first])) {} }
    assert_raises(ArgumentError) { SpecHike.conform(isolated.with(states: [roots.first])) {} }
    assert_raises(ArgumentError) { SpecHike.conform(isolated.with(states: [{}])) {} }
  end

  def test_determinism_and_bad_action_descriptors
    edge = @graph.transitions.find { |s| s.name == "Buy" }
    [edge.with(after: edge.before), edge.with(name: ""), edge.with(after: {})].each do |bad|
      graph = @graph.with(transitions: @graph.transitions.to_a + [bad])
      assert_raises(ArgumentError) { SpecHike.conform(graph) { flunk } }
    end
    [nil, [:Buy], [[:Buy, nil]], [[:Buy, {}, 3]]].each do |bad|
      store = Store.new
      store.define_singleton_method(:enabled_actions) { bad }
      assert_raises(ArgumentError) { SpecHike.conform(@graph) { store } }
    end
    assert_raises(RuntimeError) { SpecHike.conform(@graph) { raise "factory failed" } }
  end
end
