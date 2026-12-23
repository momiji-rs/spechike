# frozen_string_literal: true

require "spechike"
require "minitest"

module SpecHike
  module Assertions
    def assert_verification(result)
      assert result.passed?, -> { result.failure_message }
    end

    def assert_invariant_violated(result, name)
      assert result.violated? && result.violated_invariants.include?(name.to_s),
             -> { "Expected #{name} to be violated, got #{result.failure_message || "a passing result"}" }
    end

    def assert_invariant_covered(result, name)
      assert result.invariant_covered?(name), -> { "#{name} never applied in #{result.checked} cases" }
    end

    def assert_state_covered(result, name)
      assert result.covered?(name), -> { "#{name} was unreachable in #{result.distinct_states} states" }
    end

    def assert_transition_covered(result, name)
      assert result.transition_covered?(name), -> { "No transition matched #{name}" }
    end

    def assert_state_graph(expected, actual)
      assert_kind_of StateGraph, expected
      assert_kind_of StateGraph, actual
      assert_equal expected.initial_states, actual.initial_states
      assert_equal expected.states, actual.states
      assert_equal expected.transitions, actual.transitions
    end
  end
end
