# frozen_string_literal: true

require "set"

module SpecHike
  StateGraph = Data.define(:initial_states, :states, :transitions) do
    def initialize(initial_states:, states:, transitions:)
      # Ruby 4 cannot copy Set directly. Copy the entries together so edges share their endpoints.
      entries = [initial_states, states, transitions].map(&:to_a)
      roots, nodes, edges = Ractor.make_shareable(entries, copy: true)
      super(initial_states: roots.to_set.freeze, states: nodes.to_set.freeze, transitions: edges.to_set.freeze)
    end

    # Ruby 3.2 Data#with skips initialize.
    def with(**changes)
      return self if changes.empty?

      self.class.new(**deconstruct_keys(nil), **changes)
    end

    def inspect
      "#<SpecHike::StateGraph #{initial_states.size} initial, #{states.size} states, #{transitions.size} transitions>"
    end

    def as_json(*)
      raise Error, "StateGraph cannot be serialized to JSON"
    end

    def to_json(*)
      raise Error, "StateGraph cannot be serialized to JSON"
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

    def marshal_load(fields) = initialize(**fields)
  end
end
