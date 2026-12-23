# frozen_string_literal: true

module SpecHike
  class Explorer
    def initialize(initial, invariants, max_states, max_transitions, graph:, cover:, cover_transitions:)
      @capture = graph
      @transition_goals = checks(cover_transitions, "transition goal") unless cover_transitions.nil?
      # Keep BFS emission order for shortest witnesses, including revisits.
      @edges = {} if graph || @transition_goals
      @max_states = positive_limit(:max_states, max_states)
      @max_transitions = positive_limit(:max_transitions, max_transitions)
      @transitions = 0
      @checks = checks(invariants, "invariant")
      @goals = checks(cover, "coverage goal") unless cover.nil?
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

      return @outcome if @outcome

      graph = StateGraph.new(Set[@initial], @queue, @edges.keys) if @capture
      return Result.passed(@parents.size, graph: graph) unless @goals || @transition_goals

      states = @goals&.to_h { |name, predicate| [name, measure(name, predicate)] }
      edges = @transition_goals&.to_h { |name, predicate| [name, measure_edges(name, predicate)] }
      complete = [states, edges].compact.all? { |goals| goals.values.all?(&:reached?) }
      CapturedResult.new(status: complete ? :passed : :uncovered, distinct_states: @parents.size, invariant: nil,
                         states: [], steps: [], graph: graph, coverage: states, transition_coverage: edges)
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
        raise ArgumentError, "Expected a nonempty action, invariant or coverage goal name"
      end

      String.new(name.to_s).freeze
    end

    def checks(predicates, kind)
      unless predicates.is_a?(Hash) && !predicates.empty?
        raise ArgumentError, "Expected a nonempty hash of named #{kind}s"
      end

      predicates.each_with_object({}) do |(name, predicate), checks|
        key = label(name)
        raise ArgumentError, "Duplicate #{kind} #{key}" if checks.key?(key)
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
      seen = @parents.key?(after)
      return if seen && !@edges

      after = @parents[after]&.after || @initial if seen
      edge = Step.new(action, context, before, after)
      @edges[edge] = true if @edges
      return if seen
      raise Error, "State limit #{@max_states} exceeded" if @parents.size >= @max_states

      @parents[after] = edge
      @queue << after
      check(after)
    end

    def measure(name, predicate)
      first = nil
      count = @queue.count do |state|
        next false unless evaluate(name, predicate, state.transform_keys(&:to_sym))

        first ||= state
        true
      end
      CoverageGoal.new(count, first, first && path_to(first).freeze)
    end

    def measure_edges(name, predicate)
      first = nil
      count = @edges.each_key.count do |edge|
        next false unless boolean(name, predicate.call(edge))

        first ||= edge
        true
      end
      steps = path_to(first.before).push(first).freeze if first
      CoverageGoal.new(count, first&.after, steps)
    end

    def evaluate(name, predicate, fields)
      boolean(name, predicate.call(**fields))
    end

    def boolean(name, verdict)
      return verdict if verdict.equal?(true) || verdict.equal?(false)

      raise ArgumentError, "#{name} must return true or false"
    end

    def check(state)
      fields = state.transform_keys(&:to_sym)
      @checks.each do |name, predicate|
        next if evaluate(name, predicate, fields)

        # A throw cannot cross fibers and an ensure can cancel it.
        @outcome ||= counterexample(name, state)
        throw self if Fiber.current.equal?(@owner)
        return
      end
    end

    def path_to(state)
      steps = []
      while (step = @parents.fetch(state))
        steps << step
        state = step.before
      end
      steps.reverse!
    end

    def counterexample(name, state)
      steps = path_to(state)
      Result.new(:violated, @parents.size, name, [@initial] + steps.map(&:after), steps)
    end
  end

  private_constant :Explorer

  def self.explore(initial:, invariants:, max_states: 10_000, max_transitions: 100_000, graph: false,
                   cover: nil, cover_transitions: nil, &expand)
    Explorer.new(initial, invariants, max_states, max_transitions, graph: graph,
                 cover: cover, cover_transitions: cover_transitions).run(&expand)
  end
end
