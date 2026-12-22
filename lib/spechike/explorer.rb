# frozen_string_literal: true

module SpecHike
  class Explorer
    def initialize(initial, invariants, max_states, max_transitions)
      @max_states = positive_limit(:max_states, max_states)
      @max_transitions = positive_limit(:max_transitions, max_transitions)
      @transitions = 0
      @checks = checks(invariants)
      @initial = snapshot(initial)
      @fields = @initial.keys.sort
      @parents = { @initial => nil }
      @queue = [@initial]
    end

    def run(&expand)
      raise ArgumentError, "Expected a transition block" unless expand

      @owner = Fiber.current
      catch(self) do
        check(@initial)
        @queue.each do |state|
          expand_state(state, &expand)
          break if @outcome
        end
      end
      raise @outcome if @outcome.is_a?(Exception)

      @outcome || Result.new(:passed, @parents.size, nil, [], [])
    ensure
      @owner = nil
    end

    private

    def positive_limit(name, value)
      return value if value.is_a?(Integer) && value.positive?

      raise ArgumentError, "#{name} must be a positive integer"
    end

    def label(name)
      unless (name.is_a?(String) || name.is_a?(Symbol)) && !name.to_s.strip.empty?
        raise ArgumentError, "Expected a nonempty action or invariant name"
      end

      name.to_s.dup.freeze
    end

    def checks(invariants)
      unless invariants.is_a?(Hash) && !invariants.empty?
        raise ArgumentError, "Expected a nonempty hash of named invariants"
      end

      invariants.each_with_object({}) do |(name, predicate), checks|
        key = label(name)
        raise ArgumentError, "Duplicate invariant #{key}" if checks.key?(key)
        raise ArgumentError, "Expected a callable for #{key}" unless predicate.respond_to?(:call)

        checks[key] = predicate
      end
    end

    def snapshot(state)
      raise ArgumentError, "Expected a nonempty state hash" unless state.is_a?(Hash) && !state.empty?

      copy = Trace.model_snapshot(state)
      if @fields && copy.keys.sort != @fields
        raise ArgumentError, "Successor fields differ from the initial state"
      end

      copy
    end

    def expand_state(state)
      active = true
      step = lambda do |*args, **context|
        completed = false
        raise Error, "Transition outside its source state" unless active

        discover(state, *args, **context) unless @outcome
        completed = true
      rescue Exception => error
        # The caller can rescue even non-StandardError failures around step.call.
        @outcome ||= error
        raise
      ensure
        @outcome ||= Error.new("Transition did not complete") unless completed
      end
      yield step, **state.transform_keys(&:to_sym)
    ensure
      active = false
    end

    def discover(before, action, successor, **context)
      @transitions += 1
      raise Error, "Transition limit #{@max_transitions} exceeded" if @transitions > @max_transitions

      action = label(action)
      after = snapshot(successor)
      context = Trace.model_snapshot(context)
      return if @parents.key?(after)
      raise Error, "State limit #{@max_states} exceeded" if @parents.size >= @max_states

      @parents[after] = Step.new(action, context, before, after)
      @queue << after
      check(after)
    end

    def check(state)
      fields = state.transform_keys(&:to_sym)
      @checks.each do |name, predicate|
        verdict = predicate.call(**fields)
        next if verdict.equal?(true)
        raise ArgumentError, "#{name} must return true or false" unless verdict.equal?(false)

        # A throw cannot cross fibers and an ensure can cancel it.
        @outcome ||= counterexample(name, state)
        throw self if Fiber.current.equal?(@owner)
        return
      end
    end

    def counterexample(name, state)
      steps = []
      while (step = @parents.fetch(state))
        steps << step
        state = step.before
      end
      steps.reverse!
      Result.new(:violated, @parents.size, name, [@initial] + steps.map(&:after), steps)
    end
  end

  private_constant :Explorer

  def self.explore(initial:, invariants:, max_states: 10_000, max_transitions: 100_000, &expand)
    Explorer.new(initial, invariants, max_states, max_transitions).run(&expand)
  end
end
