# frozen_string_literal: true

require "json"
require "tmpdir"
require_relative "spechike/version"
require_relative "spechike/jar"

module SpecHike
  class Error < StandardError; end
  class TimeoutError < Error; end

  class VerificationFailure < Error
    attr_reader :result

    def initialize(result)
      @result = result
      super(result.failure_message)
    end
  end

  class Violation < VerificationFailure; end
  class MissingCoverage < VerificationFailure; end

  CoverageGoal = Data.define(:count, :state, :steps) do
    def reached? = count.positive?

    def to_h
      super.merge(steps: steps&.map(&:to_h))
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

    def coverage
      raise Error, "A violation stops exploration before coverage is complete" if violated?

      @captured_coverage || raise(Error, "Run exploration with cover: to collect coverage")
    end

    def covered?(name)
      unless name.is_a?(String) || name.is_a?(Symbol)
        raise ArgumentError, "Expected a string or symbol coverage goal name"
      end

      coverage.fetch(name.to_s) { raise ArgumentError, "Unknown coverage goal #{name.inspect}" }.reached?
    end

    def passed? = status == :passed
    def violated? = status == :violated
    def uncovered? = status == :uncovered

    def violated_invariants = Array(invariant)

    def violation_message
      return unless violated?

      path = steps.empty? ? "initial state" : steps.map(&:name).join(" -> ")
      "#{invariant} violated (#{path})"
    end

    def failure_message
      return if passed?
      return violation_message if violated?

      missing = coverage.reject { |_, goal| goal.reached? }.keys
      "Unreached coverage goals: #{missing.join(", ")} (#{distinct_states} distinct states)"
    end

    def verify!
      raise Violation, self if violated?
      raise MissingCoverage, self if uncovered?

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

  # Keep the native Data marshal format for results without captured data.
  class CapturedResult < Result
    def initialize(graph:, coverage: nil, **fields)
      if graph && !graph.is_a?(StateGraph)
        raise ArgumentError, "Expected a SpecHike state graph"
      end

      @captured_graph = graph
      @captured_coverage = Ractor.make_shareable(coverage, copy: true)
      super(**fields)
    end

    def ==(other)
      super && @captured_graph == other.captured_graph && @captured_coverage == other.captured_coverage
    end

    def eql?(other)
      super && @captured_graph.eql?(other.captured_graph) && @captured_coverage.eql?(other.captured_coverage)
    end

    def hash = [super, @captured_graph, @captured_coverage].hash

    def to_h
      return super unless @captured_coverage

      super.merge(coverage: coverage.transform_values(&:to_h))
    end

    def with(**changes)
      return self if changes.empty?
      raise ArgumentError, "unknown keyword: :graph" if changes.key?(:graph)
      raise ArgumentError, "unknown keyword: :coverage" if changes.key?(:coverage)
      if @captured_coverage && changes.fetch(:status, status) != status
        raise ArgumentError, "Cannot change the status of a result with coverage"
      end

      self.class.new(**deconstruct_keys(nil), graph: @captured_graph, coverage: @captured_coverage, **changes)
    end

    protected

    attr_reader :captured_graph, :captured_coverage

    private

    def marshal_dump
      [deconstruct_keys(nil), @captured_graph, @captured_coverage]
    end

    def marshal_load(data)
      fields, graph, coverage = data
      initialize(**fields, graph: graph, coverage: coverage)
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
require_relative "spechike/report"
