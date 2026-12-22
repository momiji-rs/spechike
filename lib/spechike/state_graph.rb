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
        in [Integer => id, Hash => state]
          initial.add(register(states, id, state))
        in [Integer => from, Hash => action, Integer => id, Hash => state]
          name = action["name"]
          raise Error, "Invalid TLC action name" unless name.is_a?(String) && !name.strip.empty?

          context = action.fetch("context", {})
          raise Error, "Invalid TLC action context" unless context.is_a?(Hash)

          edges.add(Step.new(name, context.freeze, states.fetch(from), register(states, id, state)))
        in ^index
          complete = true
        else
          raise Error, "Invalid TLC graph record"
        end
      end
      unless complete && states.size == count
        raise Error, "Incomplete TLC graph"
      end

      values = states.values.to_set
      if values.size != states.size
        raise Error, "Ambiguous graph: distinct TLC states share a JSON representation"
      end

      new(initial, values, edges)
    rescue JSON::ParserError, KeyError, SystemCallError => e
      raise Error, "Cannot read TLC graph (#{e.message})"
    end

    def self.register(states, id, state)
      existing = states[id] ||= state
      raise Error, "Inconsistent TLC state for fingerprint #{id}" unless existing.eql?(state)

      existing
    end
    private_class_method :register

    private

    def marshal_dump = deconstruct_keys(nil)

    def marshal_load(fields)
      initialize(**fields)
      Ractor.make_shareable(self)
    end
  end
end
