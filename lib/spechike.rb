# frozen_string_literal: true

require "json"
require "tmpdir"
require_relative "spechike/version"
require_relative "spechike/jar"

module SpecHike
  class Error < StandardError; end
  class TimeoutError < Error; end

  class Violation < Error
    attr_reader :result

    def initialize(result)
      @result = result
      super(result.violation_message)
    end
  end

  Step = Data.define(:name, :context, :before, :after)
  Result = Data.define(:status, :distinct_states, :invariant, :states, :steps) do
    def self.passed(count, graph: nil)
      return new(:passed, count, nil, [], []) unless graph

      CapturedResult.new(status: :passed, distinct_states: count, invariant: nil, states: [], steps: [], graph: graph)
    end

    def graph
      raise Error, "A violation stops exploration before the graph is complete" if violated?

      @captured_graph || raise(Error, "Run verification with graph: true to capture the state graph")
    end

    def passed? = status == :passed
    def violated? = status == :violated

    def violated_invariants = Array(invariant)

    def violation_message
      path = steps.empty? ? "initial state" : steps.map(&:name).join(" -> ")
      "#{invariant} violated (#{path})"
    end

    def verify!
      raise Violation, self if violated?

      self
    end

    def replay(&block)
      raise Error, "No counterexample to replay" unless violated?

      steps.each(&block)
    end

    def trace(*fields, sets: [], &label)
      Trace.project(self, *fields, sets: sets, &label)
    end

    def scenario(*fields, sets: [], &label)
      Trace.project(self, *fields, sets: sets, scenario: true, &label)
    end

    def to_h
      super.merge(steps: steps.map(&:to_h))
    end
  end

  # Keep the native Data marshal format for results without a graph.
  class CapturedResult < Result
    def initialize(graph:, **fields)
      raise ArgumentError, "Expected a SpecHike state graph" unless graph.is_a?(StateGraph)

      @captured_graph = graph
      super(**fields)
    end

    def ==(other) = super && @captured_graph == other.captured_graph
    def eql?(other) = super && @captured_graph.eql?(other.captured_graph)
    def hash = [super, @captured_graph].hash

    def with(**changes)
      return self if changes.empty?
      raise ArgumentError, "unknown keyword: :graph" if changes.key?(:graph)

      self.class.new(**deconstruct_keys(nil), graph: @captured_graph, **changes)
    end

    protected

    attr_reader :captured_graph

    private

    def marshal_dump
      [deconstruct_keys(nil), @captured_graph]
    end

    def marshal_load(data)
      fields, graph = data
      initialize(**fields, graph: graph)
    end
  end
  private_constant :CapturedResult

  def self.check(model, config:, jar: Jar.path, java: ENV.fetch("TLC_JAVA", "java"), timeout: 30, graph: false)
    Runner.new(jar, java, timeout, graph: graph).check(File.expand_path(model), File.expand_path(config))
  end
end

require_relative "spechike/exhaustive"
require_relative "spechike/trace"
require_relative "spechike/state_graph"
require_relative "spechike/explorer"
require_relative "spechike/scenario"
require_relative "spechike/replay"
require_relative "spechike/runner"
