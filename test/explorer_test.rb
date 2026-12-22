# frozen_string_literal: true

require_relative "test_helper"

class ExplorerTest < Minitest::Test
  def explore(initial: { n: 0 }, invariants: { Safe: ->(n:) { n < 4 } }, **limits, &block)
    SpecHike.explore(initial: initial, invariants: invariants, **limits, &block)
  end

  def test_shortest_path_wins_over_first_branch_and_retains_context
    result = explore do |step, n:|
      case n
      when 0
        step.call(:Long, { n: 1 })
        step.call("Short", { n: 2 }, id: 8)
        step.call(:AlsoShort, { n: 2 }, id: 9)
      when 1 then step.call(:Detour, { n: 3 })
      when 2, 3 then step.call(:Finish, { n: 4 })
      end
    end
    assert_equal 5, result.distinct_states
    assert_equal [0, 2, 4], result.states.map { |state| state.fetch("n") }
    assert_equal %w[Short Finish], result.replay.map(&:name)
    assert_equal result.states.each_cons(2).to_a, result.steps.map { |s| [s.before, s.after] }
    assert_equal({ "id" => 8 }, result.steps.first.context)
    assert_equal "Safe violated (Short -> Finish)", assert_raises(SpecHike::Violation) { result.verify! }.message
  end

  def test_initial_state_is_checked_before_expansion
    result = explore(initial: { n: 4 }) { flunk }
    assert_equal 1, result.distinct_states
    assert_equal "Safe violated (initial state)", result.violation_message
    assert_equal({ "n" => 4 }, result.scenario(:n).initial)
    assert_empty result.steps
  end

  def test_stops_at_first_failure_in_declaration_order
    checks = { First: ->(n:) { n < 2 }, "Second" => ->(n:) { n < 1 }, Third: ->(n:) { n.zero? } }
    result = explore(invariants: checks) do |step, **|
      step.call(:Go, { n: 1 })
      flunk
    end
    assert_equal "Second", result.invariant
  end

  def test_cycles_self_loops_and_dead_ends
    expanded = []
    checked = []
    predicate = ->(n:) { checked << n; true }
    result = explore(invariants: { Seen: predicate }, max_states: 3, max_transitions: 4) do |step, n:|
      expanded << n
      next if n == 2

      step.call(:Reset, { n: 0 })
      step.call(:Increment, { n: n + 1 })
    end
    assert_equal [0, 1, 2], expanded
    assert_equal expanded, checked
    assert_equal 3, result.distinct_states
    assert_same result, result.verify!
    assert_empty result.states
    assert_empty result.steps
  end

  def test_snapshots_inputs_action_names_and_context_before_returning_to_the_generator
    name = +"Go"
    initial = { items: [{ name: +"before" }] }
    buffer = [+"after"]
    checks = { Stable: ->(items:) { items != ["bad"] } }
    result = explore(initial: initial, invariants: checks) do |step, items:|
      assert_predicate items, :frozen?
      assert_predicate items.first, :frozen?
      if items.first.is_a?(Hash)
        assert_raises(FrozenError) { items.first.fetch("name").clear }
        step.call(name, { items: buffer }, args: buffer)
        name.clear
        initial[:items].clear
        buffer.first.clear
        buffer.clear
      else
        assert_equal ["after"], items
        step.call(:Fail, { items: ["bad"] })
      end
    end
    assert_equal "before", result.states.first.dig("items", 0, "name")
    assert_equal "Go", result.steps.first.name
    assert_equal({ "args" => ["after"] }, result.steps.first.context)
    assert_raises(FrozenError) { result.steps.first.context.fetch("args").clear }
  end

  def test_handles_long_paths_without_recursion
    result = explore(invariants: { End: ->(n:) { n < 3000 } }) do |step, n:|
      step.call(:Next, { n: n + 1 })
    end
    assert_equal 3000, result.steps.length
  end

  def test_limits_raise_instead_of_reporting_partial_success
    error = assert_raises(SpecHike::Error) do
      explore(max_states: 2) { |step, n:| step.call(:Next, { n: n + 1 }) if n < 2 }
    end
    assert_match(/State limit 2/, error.message)
    error = assert_raises(SpecHike::Error) do
      explore(max_transitions: 1) { |step, **s| 2.times { step.call(:Wait, s) } }
    end
    assert_match(/Transition limit 1/, error.message)
    assert_raises(ArgumentError) { explore(max_states: 0) {} }
    assert_raises(ArgumentError) { explore(max_transitions: 1.5) {} }
  end

  def test_rescuing_a_step_cannot_hide_an_incomplete_search
    [{ max_states: 1 }, { max_transitions: 1 }].each do |limits|
      error = assert_raises(SpecHike::Error) do
        explore(**limits) do |step, n:|
          step.call(:Increment, { n: n + 1 }) if n < 2
        rescue StandardError
          next
        end
      end
      assert_match(/limit 1 exceeded/, error.message)
    end
  end

  def test_rescuing_a_step_cannot_hide_an_invalid_successor_verdict
    checks = { Valid: ->(n:) { true if n.zero? } }
    error = assert_raises(ArgumentError) do
      explore(invariants: checks) do |step, n:|
        step.call(:Increment, { n: 1 }) if n.zero?
      rescue ArgumentError
        next
      end
    end
    assert_equal "Valid must return true or false", error.message
  end

  def test_rejects_missing_and_ambiguous_checks
    assert_raises(ArgumentError) { explore }
    assert_raises(ArgumentError) { explore(invariants: {}) {} }
    assert_raises(ArgumentError) { explore(invariants: { "" => -> { true } }) {} }
    assert_raises(ArgumentError) { explore(invariants: { Broken: false }) {} }
    assert_raises(ArgumentError) { explore(invariants: { Broken: ->(**) { nil } }) {} }
    check = ->(**) { true }
    assert_raises(ArgumentError) { explore(invariants: { X: check, "X" => check }) {} }
  end

  def test_rejects_malformed_transitions
    assert_raises(ArgumentError) { explore(initial: {}) {} }
    assert_raises(ArgumentError) { explore { |step, **s| step.call(" ", s) } }
    assert_raises(ArgumentError) { explore { |step, **| step.call(:Go, { x: 0 }) } }
    assert_raises(SpecHike::Error) { explore { |step, **s| step.call(:Go, s, bad: Object.new) } }
    assert_raises(SpecHike::Error) { explore(initial: { n: 0, "n" => 1 }) {} }
    assert_raises(SpecHike::Error) { explore(initial: { n: Float::NAN }) {} }
  end

  def test_rejects_hash_behaviour_that_would_be_lost_in_a_snapshot
    [Hash.new(0), Hash.new { 3 }, {}.compare_by_identity, Class.new(Hash).new].each do |map|
      assert_raises(SpecHike::Error) { explore(initial: { n: [map] }) { flunk } }
    end
  end

  def test_a_transition_cannot_be_reused_outside_its_expansion
    saved = nil
    explore { |step, **| saved = step }
    assert_raises(SpecHike::Error) { saved.call(:Late, { n: 1 }) }
  end

  def test_a_resumed_fiber_cannot_lose_a_violation
    result = explore do |step, n:|
      next unless n.zero?

      Fiber.new do
        step.call(:Go, { n: 4 })
        step.call(:Ignored, { n: 5 })
      end.resume
    rescue UncaughtThrowError
      next
    end
    assert_equal "Safe", result.invariant
    assert_equal ["Go"], result.steps.map(&:name)
  end

  def test_ensure_cannot_suppress_the_first_violation_or_expand_past_it
    expanded = []
    result = explore do |step, n:|
      expanded << n
      step.call(:Go, { n: 4 })
    ensure
      next
    end
    assert_equal "Safe", result.invariant
    assert_equal [0], expanded
  end

  def test_a_rescued_failure_prevents_later_checks_in_the_same_expansion
    checked = []
    check = ->(n:) { checked << n; n.zero? ? true : nil }
    assert_raises(ArgumentError) do
      explore(invariants: { Complete: check }) do |step, **|
        begin
          step.call(:First, { n: 1 })
        rescue ArgumentError
          step.call(:Second, { n: 2 })
        end
      end
    end
    assert_equal [0, 1], checked
  end

  def test_ensure_cannot_suppress_a_limit_error
    assert_raises(SpecHike::Error) do
      explore(max_states: 1) do |step, **|
        step.call(:Go, { n: 1 })
      ensure
        next
      end
    end
  end

  def test_a_rescued_invariant_exception_still_aborts_the_search
    failure = NotImplementedError.new("incomplete predicate")
    check = ->(n:) { n.zero? || raise(failure) }
    error = assert_raises(NotImplementedError) do
      explore(invariants: { Complete: check }) do |step, n:|
        step.call(:Go, { n: 1 }) if n.zero?
      rescue NotImplementedError
        next
      end
    end
    assert_same failure, error
  end

  def test_nonlocal_exit_from_a_predicate_cannot_skip_a_verdict
    check = ->(n:) { n.zero? || throw(:stop) }
    error = assert_raises(SpecHike::Error) do
      explore(invariants: { Complete: check }) do |step, n:|
        catch(:stop) { step.call(:Go, { n: 1 }) } if n.zero?
      end
    end
    assert_equal "Transition did not complete", error.message
  end

  def test_a_rescued_expired_transition_aborts_a_later_expansion
    saved = nil
    error = assert_raises(SpecHike::Error) do
      explore do |step, n:|
        saved ||= step
        saved.call(:Go, { n: n + 1 })
      rescue SpecHike::Error
        next
      end
    end
    assert_match(/outside its source state/, error.message)
  end

  def test_propagates_model_errors
    assert_raises(ZeroDivisionError) { explore { raise ZeroDivisionError } }
    assert_raises(KeyError) { explore(invariants: { Broken: ->(**) { raise KeyError } }) {} }
  end
end
