# frozen_string_literal: true

require_relative "test_helper"
require "spechike/rspec"

class TransitionCoverageTest < Minitest::Test
  include RSpec::Matchers

  def cycle(goals, **options)
    @report = SpecHike::Report.new
    @report.explore("ring", initial: { n: 0 }, invariants: { Safe: ->(n:) { n < 3 } },
                    cover_transitions: goals, **options) do |step, n:|
      2.times { step.call(:Stay, { n: n }) }
      step.call(:Next, { n: (n + 1) % 3 }, id: 1)
      step.call(:Next, { n: 1 }, id: 2) if n.zero?
    end
  end

  def test_distinct_labeled_edges_include_self_loops_revisits_and_parameters
    seen = []
    goals = {
      Stay: ->(edge) { edge.before == edge.after },
      Return: ->(edge) { edge.before["n"] == 2 && edge.after["n"].zero? },
      Second: ->(edge) { edge.context["id"] == 2 },
      All: lambda do |edge|
        seen << edge
        true
      end
    }
    result = cycle(goals)
    assert_same result, result.verify!
    assert_equal 7, seen.size
    assert_equal seen.uniq, seen
    assert_equal({ "Stay" => 3, "Return" => 1, "Second" => 1, "All" => 7 },
                 @report.to_h[:checks]["ring"][:transitions_covered])
    expect(result).to cover_transition(:Return)
    assert_equal %w[Next Next Next], result.transition_coverage["Return"].steps.map(&:name)
    assert_equal [2], result.transition_coverage["Second"].steps.map { |s| s.context["id"] }
    assert_equal ["Stay"], result.transition_coverage["Stay"].steps.map(&:name)
    assert_raises(SpecHike::Error) { result.graph }
    assert_raises(SpecHike::Error) { result.covered?(:Stay) }
    assert_raises(ArgumentError) { expect(result).not_to cover_transition(:Typo) }
    error = assert_raises(RSpec::Expectations::ExpectationNotMetError) { expect(result).not_to cover_transition(:Stay) }
    assert_match(/Stay/, error.message)
  end

  def test_independent_namespaces_and_immutable_copies
    result = cycle({ Goal: ->(s) { s.name == "Missing" } },
                   cover: { Goal: ->(n:) { n == 2 } }, graph: true)
    expect(result).to cover_state("Goal")
    expect(result).not_to cover_transition("Goal")
    assert result.uncovered?
    assert_equal 7, result.graph.transitions.size
    assert_nil result.transition_coverage["Goal"].steps
    error = assert_raises(SpecHike::MissingCoverage) { result.verify! }
    assert_match(/transition Goal/, error.message)
    assert_raises(ArgumentError) { result.with(transition_coverage: {}) }
    copy = Marshal.load(Marshal.dump(result)).with(status: :uncovered)
    assert_equal result, copy
    assert Ractor.shareable?(copy.transition_coverage)
    assert_equal 0, copy.to_h.dig(:transition_coverage, "Goal", :count)
    assert_equal 1, copy.to_h.dig(:coverage, "Goal", :count)
    error = assert_raises(RSpec::Expectations::ExpectationNotMetError) { expect(copy).to cover_transition(:Goal) }
    assert_match(/Goal/, error.message)
  end

  def test_no_edges_and_early_abort
    result = SpecHike.explore(initial: { n: 1 }, invariants: { Safe: ->(**) { true } },
                              cover_transitions: { Any: ->(_) { flunk } }) {}
    assert result.uncovered?
    assert_raises(SpecHike::MissingCoverage) { result.verify! }
    assert_raises(ArgumentError) { cycle({ Bad: ->(_) { nil } }) }
    assert_raises(ArgumentError) { cycle({}) }
    assert_raises(SpecHike::Error) { cycle({ Bad: ->(_) { flunk } }, max_transitions: 2) }
    failed = cycle({ Bad: ->(_) { flunk } }, invariants: { Fail: ->(**) { false } })
    assert failed.violated?
    assert_raises(SpecHike::Error) { failed.transition_coverage }
  end
end
