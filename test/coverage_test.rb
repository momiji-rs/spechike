# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"

class CoverageTest < Minitest::Test
  include RSpec::Matchers

  def explore(goals, **options)
    SpecHike.explore(initial: { n: 0 }, invariants: { Safe: ->(n:) { n >= 0 } },
                     cover: goals, **options) do |step, n:|
      step.call(:Stay, { n: n })
      step.call(:Next, { n: n + 1 }) if n < 3
      step.call(:Skip, { n: 2 }, distance: 2) if n.zero?
      step.call(:Back, { n: 0 }) if n == 3
    end
  end

  def test_counts_distinct_states_and_keeps_a_shortest_witness_without_a_graph
    visited = []
    later_state = lambda do |n:|
      visited << n
      n >= 2
    end
    result = explore({ Start: ->(n:) { n.zero? }, Later: later_state, End: ->(n:) { n == 3 } })
    assert_same result, result.verify!
    assert_equal [0, 1, 2, 3], visited
    assert_empty result.coverage.fetch("Start").steps
    assert_equal({ "n" => 0 }, result.coverage.fetch("Start").state)
    later = result.coverage.fetch("Later")
    assert_equal 2, later.count
    assert_equal({ "n" => 2 }, later.state)
    assert_equal %w[Skip], later.steps.map(&:name)
    assert_equal({ "distance" => 2 }, later.steps.first.context)
    assert_equal %w[Skip Next], result.coverage.fetch("End").steps.map(&:name)
    assert_raises(SpecHike::Error) { result.graph }
    assert_nil result.failure_message
    expect(result).to pass_verification
    expect(result).to cover_state("End")
  end

  def test_unreached_goals_fail_verification_without_a_counterexample
    result = explore({ Low: ->(n:) { n < 0 }, Hit: ->(n:) { n > 0 }, High: ->(n:) { n >= 4 } }, graph: true)
    assert_equal :uncovered, result.status
    assert result.uncovered?
    refute result.passed?
    refute result.violated?
    assert_nil result.violation_message
    assert_nil result.invariant
    assert_empty result.steps
    assert_empty result.violated_invariants
    assert_equal 4, result.graph.states.size
    assert_equal 0, result.coverage.fetch("High").count
    assert_nil result.coverage.fetch("High").state
    assert_nil result.coverage.fetch("High").steps
    error = assert_raises(SpecHike::MissingCoverage) { result.verify! }
    assert_same result, error.result
    assert_equal "Unreached coverage goals: Low, High (4 distinct states)", error.message
    expect(result).to cover_state(:Hit)
    expect(result).not_to cover_state(:High)
    failure = RSpec::Expectations::ExpectationNotMetError
    assert_equal error.message, assert_raises(failure) { expect(result).to pass_verification }.message
    assert_match(/High.*4 distinct states/, assert_raises(failure) { expect(result).to cover_state(:High) }.message)
    assert_match(/Unreached/, assert_raises(failure) { expect(result).to violate_invariant(:Safe) }.message)
  end

  def test_a_copy_cannot_contradict_its_coverage
    result = explore({ Never: ->(**) { false } })
    assert_raises(ArgumentError) { result.with(status: :passed) }
    copy = Marshal.load(Marshal.dump(result)).with(status: :uncovered)
    assert_raises(SpecHike::MissingCoverage) { copy.verify! }
    assert_raises(SpecHike::Error) { copy.graph }
    assert_raises(SpecHike::Error) { copy.replay.to_a }
  end

  def test_query_names_follow_the_same_rules_as_declarations
    result = explore({ "1" => ->(**) { true } })
    assert result.covered?("1")
    assert_raises(ArgumentError) { result.covered?(1) }
    assert_raises(ArgumentError) { expect(result).to cover_state(1) }
  end

  def test_unexpected_reachability_shows_the_witness
    result = explore({ Start: ->(n:) { n.zero? }, End: ->(n:) { n == 3 } })
    failure = RSpec::Expectations::ExpectationNotMetError
    assert_match(/End.*Skip -> Next/, assert_raises(failure) { expect(result).not_to cover_state(:End) }.message)
    assert_match(/Start.*initial state/, assert_raises(failure) { expect(result).not_to cover_state(:Start) }.message)
  end

  def test_incomplete_search_does_not_run_goals
    goals = { Hit: ->(**) { flunk "incomplete coverage" } }
    result = explore(goals, invariants: { Small: ->(n:) { n < 2 } })
    expect(result).to violate_invariant(:Small)
    assert_equal result.violation_message, result.failure_message
    assert_raises(SpecHike::Violation) { result.verify! }
    assert_raises(SpecHike::Error) { expect(result).not_to cover_state(:Hit) }
    assert_raises(SpecHike::Error) { explore(goals, max_states: 2) }
    assert_raises(SpecHike::Error) { explore(goals, max_transitions: 2) }
  end

  def test_rejects_invalid_goals_and_unknown_names_even_with_negation
    yes = ->(**) { true }
    [false, {}, [], { "" => yes }, { a: true }, { a: yes, "a" => yes }, { a: ->(**) { 1 } }].each do |goals|
      assert_raises(ArgumentError) { explore(goals) }
    end
    assert_raises(SpecHike::Error) { explore(nil).coverage }
    assert_raises(ArgumentError) { expect(explore({ Hit: yes })).not_to cover_state(:Typo) }
    assert_raises(ZeroDivisionError) { explore({ Goal: ->(n:) { 1 / n == 1 } }) }
  end

  def test_coverage_does_not_freeze_or_follow_caller_data
    name = +"Start"
    metadata = []
    name.instance_variable_set(:@metadata, metadata)
    result = explore({ name => ->(n:) { n.zero? } })
    metadata << :changed
    name.replace("Other")
    assert Ractor.shareable?(result.coverage)
    expect(result).to cover_state(:Start)
  end

  def test_witnesses_capture_string_content_without_caller_callbacks
    callback = proc {}
    text = lambda do |value|
      string = String.new(value)
      string.instance_variable_set(:@callback, callback)
      string.freeze
    end

    result = SpecHike.explore(
      initial: { text.call("phase") => text.call("start") },
      invariants: { Valid: ->(**) { true } },
      cover: { text.call("Done") => ->(phase:) { phase == "end" } }
    ) do |step, phase:|
      next unless phase == "start"

      step.call(text.call("Move"), { phase: text.call("end") }, data: [{ text.call("id") => text.call("一") }])
    end

    goal = result.verify!.coverage.fetch("Done")
    step = goal.steps.fetch(0)
    assert_equal "Move", step.name
    assert_equal({ "phase" => "start" }, step.before)
    assert_equal({ "phase" => "end" }, goal.state)
    assert_equal({ "data" => [{ "id" => "一" }] }, step.context)
    assert Ractor.shareable?(result.coverage)
    assert_equal result, Marshal.load(Marshal.dump(result))
    refute callback.frozen?
  end

  def test_witnesses_survive_copy_serialization_and_comparison
    result = explore({ Hit: ->(n:) { n == 2 } }, graph: true)
    other = explore({ Hit: ->(n:) { n == 3 } }, graph: true)
    refute_equal result, other
    refute result.eql?(other)
    assert_equal 2, [result, other].uniq.size
    assert_raises(ArgumentError) { result.with(coverage: {}) }
    copy = Marshal.load(Marshal.dump(result)).with(status: :passed)
    assert_equal result, copy
    assert_equal result.hash, copy.hash
    assert result.eql?(copy)
    assert Ractor.shareable?(copy.coverage)
    assert Ractor.shareable?(result.coverage)
    assert_equal result.graph, copy.graph
    assert_equal "Skip", JSON.parse(JSON.generate(copy.to_h)).dig("coverage", "Hit", "steps", 0, "name")
    assert_nil explore({ Never: ->(**) { false } }).to_h.dig(:coverage, "Never", :steps)
  end
end
