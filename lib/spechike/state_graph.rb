# frozen_string_literal: true

require "set"

module SpecHike
  StateGraph = Data.define(:initial_states, :states, :transitions) do
    def initialize(initial_states:, states:, transitions:)
      super(initial_states: initial_states.freeze, states: states.freeze, transitions: transitions.freeze)
    end

    def inspect
      "#<SpecHike::StateGraph #{initial_states.size} initial, #{states.size} states, #{transitions.size} transitions>"
    end

    def self.read_tlc(path, count)
      initial = Set.new
      states = {}
      edges = Set.new
      complete = false
      File.foreach(path).with_index do |line, index|
        raise Error, "Unexpected data after TLC graph" if complete

        case JSON.parse(line, freeze: true)
        in [Hash => state]
          initial.add(state)
          states[state] = state
        in [Hash => from, Hash => action, Hash => to]
          name = action["name"]
          raise Error, "Invalid TLC action name" unless name.is_a?(String) && !name.strip.empty?

          context = action.fetch("context", {})
          raise Error, "Invalid TLC action context" unless context.is_a?(Hash)

          edges.add(Step.new(name, context.freeze, states.fetch(from), states[to] ||= to))
        in ^index
          complete = true
        else
          raise Error, "Invalid TLC graph record"
        end
      end
      unless complete && !initial.empty? && states.size == count
        raise Error, "Incomplete TLC graph"
      end

      new(initial, states.keys.to_set, edges)
    rescue JSON::ParserError, KeyError, SystemCallError => e
      raise Error, "Cannot read TLC graph (#{e.message})"
    end
  end
end
