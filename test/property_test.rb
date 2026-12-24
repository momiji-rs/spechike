# frozen_string_literal: true

require_relative "test_helper"
require_relative "../examples/refunds"

class PropertyTest < Minitest::Test
  class BrokenRefund < RefundBalance
    def apply(*)
      @refunded += 2
    end
  end

  def self.answer = 42

  def setup
    @report = SpecHike::Report.new
    @function = SpecHike::Lean.from_method(RefundBalance.method(:remaining), paid: Integer, refunded: Integer)
    @model = {
      initial: { paid: 2, refunded: 0, result: 2 },
      transitions: lambda do |step, paid:, refunded:, result:|
        step.call(:Refund, { paid: paid, refunded: refunded + 1, result: result - 1 }) if result.positive?
      end,
      project: ->(**state) { state }
    }
    @factory = ->(root) { RefundBalance.new(root.fetch("paid")) }
  end

  def check(name = :Conservation, claim = "result + refunded == paid", lean: nil, **options)
    @report.property(name, @function, claim, domains: { paid: 0..2, refunded: 0..2 }, lean: lean, **options)
  end

  def evidence(name = "Conservation")
    @report.to_h[:checks].fetch(name).fetch(:evidence)
  end

  def test_projected_values_cannot_override_claim_semantics
    function = SpecHike::Lean.function(:n, body: "[n]")
    observation = [1]
    def observation.sum = 0
    model = { initial: { n: 1 }, transitions: ->(*) {}, project: ->(n:) { { n: n, result: observation } } }
    row = @report.property(:Zero, function, "result.sum == 0", domains: { n: [0] }, lean: nil, model: model)
    assert row.exhaustive.passed?
    assert row.model.violated?
    refute row.passed?
    refute @report.passed?

    correct = @report.property(:Identity, function, "result.sum == n",
                               domains: { n: [0] }, lean: nil, model: model)
    assert correct.passed?
  end

  def test_projected_inputs_and_results_come_from_the_actual_hash_entries
    identity = SpecHike::Lean.function(:n, body: "n")
    model = { initial: { n: 0 }, transitions: ->(*) {} }
    options = { domains: { n: [0] }, lean: nil, model: model }
    wrong_input = { n: 5, result: 0 }
    def wrong_input.except(*) = { n: 0 }
    def wrong_input.each_pair = yield(:n, 0)
    model[:project] = ->(**) { wrong_input.freeze }
    input = @report.property(:WrongInput, identity, "result == 0", **options)

    wrong_result = { n: 0, result: 5 }
    def wrong_result.fetch(*) = 0
    model[:project] = ->(**) { wrong_result.freeze }
    output = @report.property(:WrongResult, identity, "result == 0", **options)
    assert input.exhaustive.passed?
    assert output.exhaustive.passed?
    assert input.model.violated?
    assert output.model.violated?
    refute @report.passed?
  end

  def test_projected_hash_cannot_hide_or_invent_fields
    identity = SpecHike::Lean.function(:n, body: "n")
    model = { initial: { n: 0 }, transitions: ->(*) {} }
    [{ n: 0 }, { n: 0, result: 0, extra: 1 }].each_with_index do |fields, index|
      def fields.key?(*) = true
      def fields.except(*) = { n: 0 }
      def fields.fetch(*) = 0
      model[:project] = ->(**) { fields }
      assert_raises(ArgumentError) do
        @report.property("Invalid#{index}", identity, "result == 0", domains: { n: [0] }, lean: nil, model: model)
      end
    end
    refute @report.passed?
  end

  def test_correct_projection_does_not_invoke_hash_overrides_or_mutate_the_caller
    fields = { n: 1, result: 1 }
    %i[except fetch key? each_pair each_with_object values_at].each do |name|
      fields.define_singleton_method(name) { |*| raise "unexpected dispatch" }
    end
    model = { initial: { n: 1 }, project: ->(**) { fields }, transitions: ->(*) {} }
    identity = SpecHike::Lean.function(:n, body: "n")
    row = @report.property(:Identity, identity, "result == n", domains: { n: [1] }, lean: nil, model: model)
    assert row.passed?
    assert_equal({ n: 1, result: 1 }, fields)
    refute fields.frozen?
  end

  def test_domain_snapshots_preserve_array_contents_despite_a_replaced_map
    values = [1]
    def values.map(*) = [0]
    def values.singleton_methods(*) = []
    function = SpecHike::Lean.function(:xs, types: { xs: [Integer] }, body: "xs.sum")
    domain = [values]
    def domain.each_entry = yield([0])
    row = @report.property(:Zero, function, "result == 0", domains: { xs: domain }, lean: nil)
    nested = @report.property(:Nested, function, "result == 0", domains: { xs: [values] }, lean: nil)
    assert nested.exhaustive.violated?
    assert row.exhaustive.violated?
    assert_equal [1], row.exhaustive.counterexamples.fetch("Zero").fetch(:xs)
    refute @report.passed?
  end

  def test_model_and_implementation_observe_actual_array_contents
    xs = [1]
    def xs.map(*) = [0]
    function = SpecHike::Lean.function(:xs, types: { xs: [Integer] }, body: "xs.sum")
    model = { initial: { xs: xs, result: 0 }, project: ->(**state) { state }, transitions: ->(*) {} }
    options = { domains: { xs: [[0]] }, lean: nil, model: model }
    row = @report.property(:Model, function, "result == xs.sum", **options)
    assert row.model.violated?
    assert_equal [1], row.model.states.first.fetch("xs")

    adapter = Struct.new(:snapshot, :enabled_actions)
    state = { xs: [0], result: 0 }
    model[:initial] = state
    factory = ->(*) { adapter.new({ xs: xs, result: 0 }, []) }
    row = @report.property(:Implementation, function, "result == xs.sum", **options, implementation: factory)
    assert row.model.passed?
    assert_equal :state, row.implementation.mismatch
    assert_equal [1], row.implementation.actual.fetch("xs")

    actions = [[:Unexpected, {}]]
    def actions.map(*) = []
    factory = ->(*) { adapter.new(state, actions) }
    row = @report.property(:Actions, function, "result == xs.sum", **options, implementation: factory)
    assert_equal :actions, row.implementation.mismatch
  end

  def test_hash_overrides_cannot_rewrite_model_or_implementation_snapshots
    actual = { n: 5, result: 0 }
    def actual.each_with_object(*) = { "n" => 0, "result" => 0 }
    def actual.each_pair = yield(:n, 0)
    identity = SpecHike::Lean.function(:n, body: "n")
    model = { initial: actual, project: ->(**fields) { fields }, transitions: ->(*) {} }
    options = { domains: { n: [0] }, lean: nil, model: model }
    model_row = @report.property(:Model, identity, "result == 0", **options)
    assert model_row.model.violated?
    assert_equal 5, model_row.model.states.first.fetch("n")

    model[:initial] = { n: 0, result: 0 }
    adapter = Struct.new(:snapshot, :enabled_actions)
    row = @report.property(:Replay, identity, "result == 0", **options, implementation: ->(*) { adapter.new(actual, []) })
    assert row.model.passed?
    assert_equal :state, row.implementation.mismatch
    assert_equal 5, row.implementation.actual.fetch("n")
    refute actual.frozen?
  end

  def test_hash_overrides_cannot_substitute_finite_domains_or_their_labels
    domains = { n: [5] }
    def domains.map = [[:n, [0]]]
    def domains.keys = [:other]
    identity = SpecHike::Lean.function(:n, body: "n")
    row = @report.property(:Inputs, identity, "result == 0", domains: domains, lean: nil)
    assert row.exhaustive.violated?
    assert_equal({ n: 5 }, row.exhaustive.counterexamples["Inputs"])
    assert_equal ["n"], @report.to_h.dig(:checks, "Inputs/exhaustive", :domains)
  end

  def test_range_subclasses_cannot_claim_missing_cases
    short = Class.new(Range) do
      def each = yield(0)
      def instance_of?(*) = true
    end.new(0, 2)
    identity = SpecHike::Lean.function(:n, body: "n")
    assert_raises(ArgumentError) do
      @report.property(:Missing, identity, "result == 0", domains: { n: short }, lean: nil)
    end
    refute @report.passed?
    assert_equal "error", @report.to_h.dig(:checks, "Missing/exhaustive", :status)
    assert_raises(ArgumentError) do
      SpecHike.exhaustive(x: [1], n: ->(x:) { short }) { { ok: true } }
    end
  end

  def test_range_overrides_cannot_hide_a_counterexample
    domain = (0...3).dup
    def domain.each = yield(0)
    def domain.begin = 1
    def domain.end = 0
    def domain.exclude_end? = false
    def domain.size = 1
    identity = SpecHike::Lean.function(:n, body: "n")
    row = @report.property(:Zero, identity, "result == 0", domains: { n: domain }, lean: nil)
    refute row.passed?
    assert_equal 3, row.exhaustive.checked
    assert_equal 3, row.exhaustive.applicable.fetch("Zero")
    assert_equal({ n: 1 }, row.exhaustive.counterexamples.fetch("Zero"))
  end

  def test_limit_domain_is_independent_of_the_engine_budget
    function = SpecHike::Lean.function(:limit, body: "limit")
    domains = { limit: 0..2 }
    row = @report.property(:Identity, function, "result == limit", domains: domains, limit: 3, lean: nil)
    assert_equal 3, row.exhaustive.checked
    assert row.passed?
    summary = @report.to_h[:checks].fetch("Identity/exhaustive")
    assert_equal ["limit"], summary[:domains]
    assert_equal 3, summary[:limit]
    assert_raises(ArgumentError) { @report.property(:Invalid, function, "result == limit", domains: [], lean: nil) }
    assert_raises(SpecHike::Error) do
      @report.property(:OverBudget, function, "result == limit", domains: domains, limit: 2, lean: nil)
    end
    refute @report.passed?
  end

  def test_constant_property_checks_one_empty_input_and_keeps_its_counterexample
    f = SpecHike::Lean.from_method(self.class.method(:answer))
    row = @report.property(:Constant, f, "result == 42", domains: {}, limit: 1, lean: nil)
    assert row.passed?
    assert_equal 1, row.exhaustive.checked
    assert_equal({ "Constant" => 1 }, row.exhaustive.applicable)
    summary = @report.to_h[:checks].fetch("Constant/exhaustive")
    assert_empty summary[:domains]
    assert_equal 1, summary[:checked]
    wrong = @report.property(:Wrong, f, "result == 0", domains: {}, lean: nil)
    assert_equal({ "Wrong" => {} }, wrong.exhaustive.counterexamples)
    assert_equal 1, wrong.exhaustive.failed_cases
    assert @report.to_h[:checks]["Wrong"][:complete]
    refute @report.passed?
  end

  def test_empty_signature_does_not_bypass_coverage_or_domain_checks
    f = SpecHike::Lean.from_method(self.class.method(:answer))
    row = @report.property(:Uncovered, f, "result == 42", domains: {}, given: "false", lean: nil)
    assert row.exhaustive.uncovered?
    assert_equal 1, row.exhaustive.checked
    assert_raises(ArgumentError) { @report.property(:NoBudget, f, "result == 42", domains: {}, limit: 0, lean: nil) }
    assert_raises(ArgumentError) { @report.property(:Extra, f, "result == 42", domains: { n: [1] }, lean: nil) }
    assert_raises(ArgumentError) { @report.property(:Missing, @function, "result == 0", domains: {}, lean: nil) }
    assert_raises(ArgumentError) { @report.exhaustive(:Empty) { flunk } }
    refute @report.passed?
  end

  def test_omitted_engines_do_not_get_credit
    row = check
    assert_nil row.proof
    assert_equal 9, row.exhaustive.checked
    assert_equal({ check: nil, status: "not_requested" }, evidence[:lean])
    assert_equal "not_requested", evidence[:model][:status]
    assert_equal "not_requested", evidence[:implementation][:status]
    assert @report.passed?
    assert_raises(ArgumentError) { check }
    refute @report.passed?
  end

  def test_model_divergence_blocks_conformance_even_for_a_weak_claim
    @model[:project] = ->(**state) { state.merge(result: 1) }
    row = check(:Weak, "result <= paid", model: @model, implementation: ->(*) { flunk })
    assert row.exhaustive.passed?
    assert row.model.violated?
    assert_equal "violated", evidence("Weak")[:model][:status]
    assert_equal "blocked", evidence("Weak")[:implementation][:status]
    refute @report.to_h[:checks]["Weak"][:complete]
    refute @report.passed?
    assert_raises(SpecHike::VerificationFailure) { row.verify! }
  end

  def test_each_observed_state_must_meet_the_guard
    row = check(model: @model, given: "refunded > 0")
    assert row.model.violated?
    assert_equal 6, row.exhaustive.applicable["Conservation"]
    refute @report.passed?
  end

  def test_missing_evidence_invalid_inputs_and_runtime_errors_cannot_pass
    assert_raises(ArgumentError) { check(:InvalidModel, model: false) }
    assert_raises(ArgumentError) { check(:InvalidFactory, model: @model, implementation: false) }
    assert_raises(ArgumentError) { check(:NoGraph, implementation: @factory) }
    assert_raises(ArgumentError) { check(:NoProof, witness: [0, 0]) }
    assert_raises(ArgumentError) { check(:NoFunction, "paid == paid") }
    assert_raises(ArgumentError) { check(:NoResult, model: @model.merge(project: ->(**) { {} })) }
    assert_raises(ArgumentError) { check(:Extra, model: @model.merge(project: ->(**s) { s.merge(extra: 0) })) }
    assert_raises(ArgumentError) { @report.property(:Fake, Object.new, "", domains: {}) }
    assert_raises(SpecHike::Error) { check(:NoTool, lean: "/missing/lean") }
    assert_equal "error", @report.to_h[:checks]["NoTool"][:status]
    assert_raises(SpecHike::Error) { @report.verify! }
  end

  def test_empty_guard_domain_and_failed_finite_check_remain_visible
    assert check(:Never, given: "paid > 10").exhaustive.uncovered?
    assert_equal "uncovered", evidence("Never")[:exhaustive][:status]
    row = check(:Bad, "result > 0")
    assert row.exhaustive.violated?
    refute row.passed?
    assert @report.to_h[:checks]["Bad"][:complete]
    assert_equal "violated", evidence("Bad")[:exhaustive][:status]
    refute @report.passed?
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_constant_property_can_link_lean_and_observed_states
      f = SpecHike::Lean.from_method(self.class.method(:answer))
      model = { initial: { value: 42 }, project: ->(value:) { { result: value } }, transitions: ->(*) {} }
      row = @report.property(:Constant, f, "result == 42", domains: {}, model: model)
      assert row.verify!
      assert_equal %w[passed proved passed not_requested], evidence("Constant").values.map { |cell| cell[:status] }
      assert_equal 1, row.model.distinct_states
      assert @report.passed?
    end

    def test_complete_matrix_links_the_same_claim_to_the_replayed_graph
      row = check(lean: "lean", model: @model, implementation: @factory)
      assert_same row, row.verify!
      assert_equal 3, row.model.distinct_states
      assert_equal row.model.graph.transitions.size, row.implementation.checked
      assert_equal %w[passed proved passed passed], evidence.values.map { |cell| cell[:status] }
      assert_equal "Conservation/lean", evidence[:lean][:check]
      assert_equal row.proof.scope[:claim], @report.to_h[:checks]["Conservation"][:claim]
      assert_raises(FrozenError) { evidence[:lean][:status].clear }
      assert @report.passed?
    end

    def test_implementation_mutation_cannot_borrow_a_green_proof
      row = check(lean: "lean", model: @model, implementation: ->(*) { BrokenRefund.new(2) })
      assert row.proof.proved?
      assert row.model.passed?
      assert_equal "mismatch", evidence[:implementation][:status]
      assert_match(/mismatch/, row.failure_message)
      refute row.passed?
      refute @report.to_h[:checks]["Conservation"][:passed]
      assert_same row, assert_raises(SpecHike::VerificationFailure) { row.verify! }.result
      refute @report.passed?
    end

    def test_small_domains_do_not_mask_an_unproved_claim
      row = check(:TooStrong, "result < 3", lean: "lean", model: @model, implementation: @factory)
      assert_equal %w[passed unproved passed passed], evidence("TooStrong").values.map { |cell| cell[:status] }
      refute row.passed?
      refute @report.passed?
    end
  end
end
