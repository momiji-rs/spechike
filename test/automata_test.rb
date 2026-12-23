# frozen_string_literal: true

require_relative "test_helper"

class AutomataTest < Minitest::Test
  # Two actions and two states, with each action disabled or leading to either state.
  TABLES = [nil, 0, 1].repeated_permutation(4).to_a.freeze

  class Machine
    def initialize(table)
      @table = table
      @position = 0
    end

    def snapshot = { position: @position }

    def enabled_actions
      [0, 1].filter_map do |choice|
        [:Choose, { id: choice }] if @table[2 * @position + choice]
      end
    end

    def apply(name, context)
      raise unless name == "Choose"

      @position = @table.fetch(2 * @position + context.fetch("id"))
    end
  end

  def test_all_pairs_of_two_state_two_action_partial_machines
    TABLES.each do |model|
      graph = SpecHike.explore(initial: { position: 0 }, graph: true,
                               invariants: { Valid: ->(position:) { position.between?(0, 1) } }) do |step, position:|
        model.slice(position * 2, 2).each_with_index do |target, id|
          step.call(:Choose, { position: target }, id: id) if target
        end
      end.graph
      width = model.first(2).include?(1) ? 4 : 2
      TABLES.each do |implementation|
        result = SpecHike.conform(graph) { Machine.new(implementation) }
        expected = model.first(width) == implementation.first(width)
        assert_equal expected, result.passed?, "model #{model.inspect} against #{implementation.inspect}"
        assert_equal graph.transitions.size, result.checked if expected
      end
    end
  end
end
