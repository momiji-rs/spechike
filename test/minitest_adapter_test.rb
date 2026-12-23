# frozen_string_literal: true

require_relative "test_helper"
require "spechike/minitest"
require "open3"

class MinitestAdapterTest < Minitest::Test
  include SpecHike::Assertions

  def test_assertion_failures_retain_diagnostics
    result = SpecHike.exhaustive(n: 0..2) { |n:| { A: n.even?, B: SpecHike.when(false) { true } } }
    assert_invariant_covered result, :A
    assert_invariant_violated result, :A
    assert_match(/A violated/, assert_raises(Minitest::Assertion) { assert_verification(result) }.message)
    assert_match(/B never applied/, assert_raises(Minitest::Assertion) { assert_invariant_covered(result, :B) }.message)
    assert_match(/B.*A violated/, assert_raises(Minitest::Assertion) { assert_invariant_violated(result, :B) }.message)
    assert_raises(ArgumentError) { assert_invariant_covered(result, :Absent) }
    ok = SpecHike.exhaustive(n: [1]) { { A: true } }
    assert_verification ok
    assert_raises(Minitest::Assertion) { assert_invariant_violated(ok, :A) }
  end

  def test_model_assertions
    result = SpecHike.explore(
      initial: { n: 1 }, graph: true, invariants: { OK: ->(**) { true } },
      cover: { One: ->(n:) { n == 1 }, Two: ->(n:) { n == 2 } },
      cover_transitions: { Stay: ->(e) { e.name == "Stay" }, Go: ->(e) { e.name == "Go" } }
    ) { |step, **state| step.call(:Stay, state) }
    assert_state_covered result, :One
    assert_transition_covered result, :Stay
    assert_state_graph result.graph, result.graph.with(states: result.graph.states)
    assert_raises(Minitest::Assertion) { assert_state_graph(result.graph, result.graph.with(transitions: [])) }
    assert_match(/Two/, assert_raises(Minitest::Assertion) { assert_state_covered(result, :Two) }.message)
    assert_match(/Go/, assert_raises(Minitest::Assertion) { assert_transition_covered(result, :Go) }.message)
    assert_raises(Minitest::Assertion) { assert_verification(result) }
  end

  def test_opt_in_does_not_load_rspec_or_globally_extend_tests
    code = <<~CODE
      abort if defined?(RSpec)
      abort if Minitest::Test.method_defined?(:assert_verification)
    CODE
    log, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "-rspechike/minitest", "-e", code)
    assert status.success?, log
  end
end
