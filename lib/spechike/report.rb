# frozen_string_literal: true

module SpecHike
  class Report
    include JsonDocument

    def initialize(bounds: {}, assumptions: [])
      @scope = Trace.model_snapshot(bounds: bounds, assumptions: assumptions)
      @checks = {}
      @rejected = []
    end

    def passed?
      @rejected.empty? && !@checks.empty? && @checks.values.all? { |entry| entry[:passed] }
    end

    def verify!
      return self if passed?

      failures = @checks.reject { |_, entry| entry[:passed] }.keys
      failures.concat(@rejected.map { |entry| entry[:error] })
      raise Error, failures.empty? ? "Empty verification report" : "Failed checks: #{failures.join(", ")}"
    end

    def to_h
      { schema: 1, spechike: VERSION, scope: @scope, passed: passed?,
        checks: @checks.dup.freeze, rejected: @rejected.dup.freeze }
    end

    def write(path)
      File.write(path, JSON.pretty_generate(to_h) + "\n")
    end

    def exhaustive(name, limit: 10_000, **domains, &block)
      exhaustive_domains(name, domains, limit, &block)
    end

    def verify(name, limit: 10_000, &declaration)
      record(name, "exhaustive") do
        raise ArgumentError, "Provide a verification block" unless declaration

        plan = Verification.new
        declaration.arity.zero? ? plan.instance_exec(&declaration) : declaration.call(plan)
        exhaustive_summary(plan.run(limit), plan.domains, limit)
      end
    end

    def explore(name, max_states: 10_000, max_transitions: 100_000, **options, &block)
      record(name, "explore") do
        invariants = options[:invariants]
        names = invariants.keys.map { |key| String.new(key.to_s) } if invariants.is_a?(Hash)
        result = SpecHike.explore(max_states: max_states, max_transitions: max_transitions, **options, &block)
        summary = model_summary(result, options[:graph])
        summary[:limits] = { states: max_states, transitions: max_transitions }
        summary[:invariants] = names
        summary[:states_covered] = result.coverage.transform_values(&:count) if options[:cover] && !result.violated?
        if options[:cover_transitions] && !result.violated?
          summary[:transitions_covered] = result.transition_coverage.transform_values(&:count)
        end
        [result, summary]
      end
    end

    def check(name, model, config:, jar: Jar.path, **options)
      record(name, "tlc") do
        result, digest = Runner.check_with_digest(model, config: config, jar: jar, **options)
        summary = model_summary(result, options[:graph])
        [result, summary.merge(model: File.basename(model), config: File.basename(config), tlc: Jar::VERSION, tlc_sha256: digest)]
      end
    end

    def compare(name, left, right)
      record(name, "graph_comparison") do
        unless left.is_a?(StateGraph) && right.is_a?(StateGraph)
          raise ArgumentError, "Expected two state graphs"
        end

        equal = left == right
        [equal, { status: equal ? "passed" : "mismatch", complete: true }]
      end
    end

    def conform(name, graph, **options, &factory)
      record(name, "conformance") do
        result = SpecHike.conform(graph, **options, &factory)
        [result, { status: result.passed? ? "passed" : "mismatch", complete: result.passed?,
                   checked: result.checked, total: result.total, mismatch: result.mismatch&.to_s,
                   steps: result.steps.map(&:name) }]
      end
    end

    def replay(name, source, &block)
      record(name, "replay") do
        events = SpecHike.replay(source, &block)
        [events, { status: "passed", complete: true, events: events.size }]
      end
    end

    private

    def exhaustive_domains(name, domains, limit, zero_arity: false, &block)
      record(name, "exhaustive") do
        raise ArgumentError, "Expected a hash of domains" unless Hash === domains

        domains = Hash.instance_method(:to_a).bind_call(domains).to_h
        result = Exhaustive.new(domains, limit, zero_arity: zero_arity, &block).run
        exhaustive_summary(result, domains, limit)
      end
    end

    def exhaustive_summary(result, domains, limit)
      rows = result.applicable.to_h do |rule, count|
        [rule, { applicable: count, violations: result.violations.fetch(rule, 0) }]
      end
      status = if result.violated?
                 "violated"
               elsif result.uncovered?
                 "uncovered"
               else
                 "passed"
               end
      [result, { status: status, complete: true, checked: result.checked, failed_cases: result.failed_cases,
                 domains: domains.keys.map(&:to_s), limit: limit, invariants: rows }]
    end

    def model_summary(result, captured)
      summary = { status: result.status.to_s, complete: !result.violated?, distinct_states: result.distinct_states }
      if result.violated?
        summary.merge!(invariant: result.invariant, steps: result.steps.map(&:name))
      elsif captured
        summary[:transitions] = result.graph.transitions.size
      end
      summary
    end

    def reject_check(engine, message)
      @rejected << { engine: engine, status: "error", error: message.freeze, passed: false, complete: false }.freeze
      raise ArgumentError, message
    end

    def record(name, engine)
      unless (name.is_a?(String) || name.is_a?(Symbol)) && !name.to_s.strip.empty?
        reject_check(engine, "Expected a report check name")
      end

      key = String.new(name.to_s).freeze
      reject_check(engine, "Duplicate check #{key}") if @checks.key?(key)

      entry = { engine: engine, passed: false, status: "incomplete", complete: false }
      @checks[key] = entry.freeze
      begin
        value, details = yield
        passed = %w[passed proved].include?(details.fetch(:status))
        @checks[key] = Ractor.make_shareable(entry.merge(details, passed: passed), copy: true)
        value
      rescue StandardError => e
        @checks[key] = entry.merge(status: "error", error: e.class.name).freeze
        raise
      end
    end
  end
end
