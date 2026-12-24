# frozen_string_literal: true

module SpecHike
  class ConformanceMismatch < VerificationFailure; end

  ConformanceResult = Data.define(:checked, :total, :mismatch, :initial, :steps, :expected, :actual) do
    def passed? = mismatch.nil?

    def failure_message
      return if passed?

      path = steps.empty? ? "initial state" : steps.map(&:name).join(" -> ")
      "#{mismatch} mismatch (#{path}): expected #{expected.inspect}, got #{actual.inspect}"
    end

    def verify!
      raise ConformanceMismatch, self unless passed?

      self
    end
  end

  class Conformance
    def initialize(graph, max_steps)
      raise ArgumentError, "Expected a state graph" unless graph.is_a?(StateGraph)
      raise ArgumentError, "Expected a positive step limit" unless max_steps.is_a?(Integer) && max_steps.positive?
      raise ArgumentError, "Missing initial states" if graph.initial_states.empty?

      @outgoing = graph.states.to_h do |state|
        unless state.is_a?(Hash) && !state.empty? && Trace.model_snapshot(state).eql?(state)
          raise ArgumentError, "Expected nonempty states with string keys"
        end

        [state, {}]
      end
      graph.transitions.each do |step|
        unless step.is_a?(Step) && @outgoing.key?(step.before) && @outgoing.key?(step.after)
          raise ArgumentError, "Transition outside the graph"
        end
        key = action(step.name, step.context)
        edges = @outgoing.fetch(step.before)
        raise ArgumentError, "Ambiguous action #{step.name} at one state" if edges.key?(key)

        edges[key] = step.with(name: key.first, context: key.last)
      end
      @roots = graph.initial_states
      @total = graph.transitions.size
      @checked = 0
      build_tree(max_steps)
    end

    def run(&factory)
      @roots.each do |root|
        mismatch = compare(factory.call(root), root, root, [])
        return mismatch if mismatch
      end

      @queue.each do |state|
        @outgoing.fetch(state).each_value do |edge|
          root, path = path_to(edge)
          instance = factory.call(root)
          mismatch = compare(instance, root, root, [])
          return mismatch if mismatch

          path.each_with_index do |step, index|
            instance.apply(step.name, step.context)
            mismatch = compare(instance, step.after, root, path, index + 1)
            return mismatch if mismatch
          end
          @checked += 1
        end
      end
      ConformanceResult.new(@checked, @total, nil, nil, [].freeze, nil, nil)
    end

    private

    def action(name, context)
      unless (name.is_a?(String) || name.is_a?(Symbol)) && !name.to_s.strip.empty? && context.is_a?(Hash)
        raise ArgumentError, "Expected an action name and context hash"
      end

      [String.new(name.to_s).freeze, Trace.model_snapshot(context)].freeze
    end

    def build_tree(limit)
      @parents = {}
      @queue = @roots.to_a
      depth = @roots.to_h { |root| [root, 0] }
      cost = 0
      @queue.each do |state|
        edges = @outgoing.fetch(state) { raise ArgumentError, "Initial state outside the graph" }
        length = depth.fetch(state) + 1
        cost += length * edges.size
        raise Error, "Conformance step limit #{limit} exceeded" if cost > limit

        edges.each_value do |step|
          next if depth.key?(step.after)

          depth[step.after] = length
          @parents[step.after] = step
          @queue << step.after
        end
      end
      raise ArgumentError, "Unreachable states in graph" unless @queue.size == @outgoing.size
    end

    def path_to(step)
      steps = [step]
      steps << @parents.fetch(steps.last.before) while @parents.key?(steps.last.before)
      [steps.last.before, steps.reverse!]
    end

    def compare(instance, state, root, path, length = 0)
      snapshot = Trace.model_snapshot(instance.snapshot)
      unless state.eql?(snapshot)
        return ConformanceResult.new(@checked, @total, :state, root, path.take(length).freeze, state, snapshot)
      end

      actions = instance.enabled_actions
      raise ArgumentError, "Expected an array of enabled actions" unless actions.is_a?(Array)

      actual = Array.instance_method(:map).bind_call(actions) do |pair|
        raise ArgumentError, "Expected [name, context]" unless pair.is_a?(Array) && pair.size == 2

        action(*pair)
      end
      expected = @outgoing.fetch(state).keys
      return if expected.to_set == actual.to_set

      ConformanceResult.new(@checked, @total, :actions, root, path.take(length).freeze, expected.freeze, actual.freeze)
    end
  end
  private_constant :Conformance

  def self.conform(graph, max_steps: 100_000, &factory)
    raise ArgumentError, "Provide a fresh implementation factory" unless factory

    Conformance.new(graph, max_steps).run(&factory)
  end
end
