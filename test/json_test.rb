# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"

class JsonTest < Minitest::Test
  def setup
    @initial = { "due" => true, "sentWhileUnresolved" => false }
    @after = { "due" => false, "sentWhileUnresolved" => true }
    @step = SpecHike::Step.new("Charge", { "attempt" => 1 }, @initial, @after)
    @scenario = SpecHike::Scenario.new(
      invariant: "NoSecondSendWhileUnresolved",
      initial: @initial,
      events: [{ "action" => "Charge", "due" => false, "sentWhileUnresolved" => true }]
    )
    @violated = SpecHike::Result.new(:violated, 2, "NoSecondSendWhileUnresolved", [@initial, @after], [@step])
    @passed = SpecHike::Result.passed(2)
    @captured = SpecHike.explore(
      initial: { n: 0 },
      invariants: { Safe: ->(n:) { n >= 0 } },
      cover: { Hit: ->(n:) { n == 1 }, Miss: ->(n:) { n == 5 } },
      cover_transitions: { Step: ->(edge) { edge.name == "Next" && edge.after["n"] == 1 } },
      graph: true
    ) do |step, n:|
      step.call(:Next, { n: n + 1 }) if n < 1
    end
  end

  def test_scenario_json_round_trips_and_matches_write
    expected = JSON.generate(@scenario.to_h)
    pretty = JSON.pretty_generate(@scenario.to_h)

    assert_equal expected, @scenario.to_json
    assert_equal expected, JSON.generate(@scenario)
    assert_equal expected, JSON.dump(@scenario)
    assert_equal pretty, JSON.pretty_generate(@scenario)
    assert_equal JSON.parse(expected), @scenario.as_json
    assert_equal @scenario, SpecHike::Scenario.parse(@scenario.as_json)
    assert_equal({ "scenario" => [JSON.parse(expected)] },
                 JSON.parse(JSON.pretty_generate({ scenario: [@scenario] })))

    Dir.mktmpdir do |dir|
      written = File.join(dir, "written.json")
      @scenario.write(written)
      assert_equal pretty, File.read(written).chomp

      {
        "to_json.json" => @scenario.to_json,
        "generate.json" => JSON.generate(@scenario),
        "pretty.json" => JSON.pretty_generate(@scenario)
      }.each do |name, body|
        path = File.join(dir, name)
        File.write(path, body)
        assert_equal @scenario, SpecHike::Scenario.load(path), name
      end
    end
  end

  def test_step_and_coverage_goal_json
    reached = @captured.coverage.fetch("Hit")
    unreached = @captured.coverage.fetch("Miss")
    nested = SpecHike::Step.new("Outer", { "inner" => @step }, @initial, @after)

    [@step, reached, unreached, nested].each do |value|
      expected = JSON.generate(value.to_h)
      assert_equal expected, value.to_json
      assert_equal expected, JSON.generate(value)
      assert_equal JSON.pretty_generate(value.to_h), JSON.pretty_generate(value)
      assert_equal JSON.parse(expected), value.as_json
    end

    assert_nil unreached.as_json.fetch("state")
    assert_nil unreached.as_json.fetch("steps")
    assert_equal JSON.parse(@step.to_json), nested.as_json.dig("context", "inner")
  end

  def test_result_and_captured_result_json
    captured_passed = SpecHike.explore(
      initial: { n: 0 },
      invariants: { Safe: ->(n:) { n >= 0 } },
      cover: { Hit: ->(n:) { n == 1 } },
      cover_transitions: { Step: ->(edge) { edge.name == "Next" && edge.after["n"] == 1 } },
      graph: true
    ) do |step, n:|
      step.call(:Next, { n: n + 1 }) if n < 1
    end

    [@passed, @violated, @captured, captured_passed].each do |result|
      expected = JSON.generate(result.to_h)
      assert_equal expected, result.to_json
      assert_equal expected, JSON.generate(result)
      assert_equal JSON.pretty_generate(result.to_h), JSON.pretty_generate(result)
      assert_equal JSON.parse(expected), result.as_json
    end

    assert_equal "violated", @violated.as_json.fetch("status")
    assert_equal "passed", @passed.as_json.fetch("status")
    [@captured, captured_passed].each do |result|
      doc = result.as_json
      assert_includes doc, "coverage"
      assert_includes doc, "transition_coverage"
      refute_includes doc, "graph"
    end
  end

  def test_report_json_matches_to_h_and_write
    empty = SpecHike::Report.new
    populated = SpecHike::Report.new(bounds: { buyers: 2 }, assumptions: ["sequential"])
    populated.exhaustive(:Stock, n: 0..1) { |n:| { Positive: SpecHike.when(n > 0) { n.positive? } } }
    assert_raises(ArgumentError) { populated.explore(" ") { flunk } }

    [empty, populated].each do |report|
      expected = JSON.generate(report.to_h)
      pretty = JSON.pretty_generate(report.to_h)

      assert_equal expected, report.to_json
      assert_equal expected, JSON.generate(report)
      assert_equal pretty, JSON.pretty_generate(report)
      assert_equal JSON.parse(expected), report.as_json
      assert_equal %w[checks passed rejected schema scope spechike], report.as_json.keys.sort

      Dir.mktmpdir do |dir|
        path = File.join(dir, "report.json")
        report.write(path)
        assert_equal pretty, File.read(path).chomp
      end
    end
  end

  def test_state_graph_refuses_json_serialization
    graph = @captured.graph
    assert_instance_of Set, graph.to_h.fetch(:states)

    [
      -> { graph.to_json },
      -> { graph.to_json(space: " ") },
      -> { graph.as_json },
      -> { graph.as_json(only: [:states]) },
      -> { JSON.generate(graph) },
      -> { JSON.pretty_generate(graph) },
      -> { JSON.dump(graph) },
      -> { JSON.generate({ graph: graph }) },
      -> { ({ graph: graph }).to_json },
      -> { SpecHike::Step.new("X", { "g" => graph }, {}, {}).as_json }
    ].each do |operation|
      error = assert_raises(SpecHike::Error, &operation)
      assert_match(/StateGraph/, error.message)
    end
  end

  def test_activesupport_spechike_then_as
    assert_activesupport_compatibility(<<~RUBY)
      require "spechike"
      require "active_support/json"
    RUBY
  end

  def test_activesupport_as_then_spechike
    assert_activesupport_compatibility(<<~RUBY)
      require "active_support/json"
      require "spechike"
    RUBY
  end

  private

  def assert_activesupport_compatibility(requires)
    lib_dir = File.expand_path("../lib", __dir__)
    script = <<~RUBY
      begin
        #{requires}
      rescue LoadError => e
        if e.path == "active_support/json" || e.message.include?("active_support/json")
          warn "MISSING_ACTIVESUPPORT"
          exit 42
        end
        raise
      end

      def assert_eq(expected, actual, label)
        return if expected == actual

        warn "FAIL \#{label}: expected \#{expected.inspect}, got \#{actual.inspect}"
        exit 1
      end

      def assert_raises_spechike(label)
        yield
        warn "FAIL \#{label}: did not raise SpecHike::Error"
        exit 1
      rescue SpecHike::Error
        nil
      end

      initial = { "due" => true, "sentWhileUnresolved" => false }
      after = { "due" => false, "sentWhileUnresolved" => true }
      step = SpecHike::Step.new("Charge", { "attempt" => 1 }, initial, after)
      scenario = SpecHike::Scenario.new(
        invariant: "NoSecondSendWhileUnresolved",
        initial: initial,
        events: [{ "action" => "Charge", "due" => false, "sentWhileUnresolved" => true }]
      )
      result = SpecHike::Result.new(:violated, 2, "NoSecondSendWhileUnresolved", [initial, after], [step])
      captured = SpecHike.explore(
        initial: { n: 0 },
        invariants: { Safe: ->(n:) { n >= 0 } },
        cover: { Hit: ->(n:) { n == 1 }, Miss: ->(n:) { n == 5 } },
        cover_transitions: { Step: ->(edge) { edge.name == "Next" && edge.after["n"] == 1 } },
        graph: true
      ) do |s, n:|
        s.call(:Next, { n: n + 1 }) if n < 1
      end
      report = SpecHike::Report.new(bounds: { buyers: 2 }, assumptions: ["sequential"])
      report.exhaustive(:Stock, n: 0..1) { |n:| { Positive: SpecHike.when(n > 0) { n.positive? } } }

      {
        "scenario" => scenario,
        "step" => step,
        "reached_goal" => captured.coverage.fetch("Hit"),
        "unreached_goal" => captured.coverage.fetch("Miss"),
        "result" => result,
        "captured" => captured,
        "report" => report
      }.each do |name, value|
        expected = JSON.generate(value.to_h)
        assert_eq(expected, value.to_json, "\#{name}.to_json")
        assert_eq(expected, ActiveSupport::JSON.encode(value), "\#{name} ActiveSupport::JSON.encode")
        assert_eq(expected, JSON.generate(value), "\#{name} JSON.generate")
        assert_eq(JSON.pretty_generate(value.to_h), JSON.pretty_generate(value), "\#{name} JSON.pretty_generate")
        assert_eq(JSON.parse(expected), value.as_json, "\#{name}.as_json")
      end

      assert_eq(%w[checks passed rejected schema scope spechike], report.as_json.keys.sort, "report.as_json keys")
      assert_eq({ "schema" => 1, "passed" => true }, report.as_json(only: [:schema, :passed]), "report.as_json only")
      assert_eq({ "schema" => 1, "passed" => true }, JSON.parse(report.to_json(only: [:schema, :passed])), "report.to_json only")
      assert_eq(scenario, SpecHike::Scenario.parse(JSON.parse(scenario.to_json)), "scenario parse to_json")
      assert_eq(scenario, SpecHike::Scenario.parse(scenario.as_json), "scenario parse as_json")

      graph = captured.graph
      assert_raises_spechike("graph.to_json") { graph.to_json }
      assert_raises_spechike("graph.as_json") { graph.as_json }
      assert_raises_spechike("JSON.generate(graph)") { JSON.generate(graph) }
      assert_raises_spechike("ActiveSupport::JSON.encode(graph)") { ActiveSupport::JSON.encode(graph) }
      assert_raises_spechike("{ graph: graph }.to_json") { ({ graph: graph }).to_json }
    RUBY

    run = -> { Open3.capture3(RbConfig.ruby, "-I#{lib_dir}", "-e", script) }
    stdout, stderr, status = defined?(Bundler) ? Bundler.with_unbundled_env(&run) : run.call

    skip "activesupport is not installed" if status.exitstatus == 42 && stderr.include?("MISSING_ACTIVESUPPORT")
    assert status.success?, "ActiveSupport subprocess failed (#{status.exitstatus}):\nstdout: #{stdout}\nstderr: #{stderr}"
  end
end
