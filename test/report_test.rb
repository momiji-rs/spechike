# frozen_string_literal: true

require_relative "test_helper"
require_relative "../examples/stock"

class ReportTest < Minitest::Test
  def setup
    @report = SpecHike::Report.new(bounds: { buyers: 2 }, assumptions: ["sequential"])
  end

  def checks = @report.to_h.fetch(:checks)

  def test_tlc_report_describes_the_snapshot_passed_to_java
    Dir.mktmpdir do |dir|
      jar = File.join(dir, "selected.jar")
      target = File.join(dir, "cached.jar")
      FileUtils.cp(SpecHike::Jar.path, target)
      File.symlink(target, jar)
      java = File.join(dir, "java")
      File.write(java, <<~SH)
        #!/bin/sh
        set -eu
        base=$(dirname "$0")
        echo changed > "$base/cached.jar"
        printf '%s' "$4" > "$base/classpath"
        cp "$4" "$base/used.jar"
        echo "1 states generated, 1 distinct states found, 0 states left on queue."
        echo "Model checking completed. No error has been found."
      SH
      File.chmod(0o700, java)
      result = @report.check(:stock, "examples/Stock.tla", config: "examples/safe.cfg", jar: jar, java: java)
      assert result.passed?
      assert_equal Digest::SHA256.file(File.join(dir, "used.jar")).hexdigest, checks["stock"][:tlc_sha256]
      refute File.exist?(File.read(File.join(dir, "classpath")))
      assert_raises(SpecHike::Error) { SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg", jar: jar) }
    end
  end

  def test_reports_keep_only_invariant_name_text
    label = String.new("Valid")
    label.instance_variable_set(:@callback, proc { flunk })
    label.freeze
    result = @report.exhaustive(:inputs, n: [1]) { { label => false } }
    [result.violations, result.counterexamples, result.applicable].each do |data|
      assert_equal ["Valid"], data.keys
      assert_empty data.keys.first.instance_variables
    end
    assert_equal 1, checks["inputs"][:invariants]["Valid"][:violations]
    invariants = { label => ->(**) { true } }
    @report.explore(:model, initial: { n: 0 }, invariants: invariants) { invariants.clear }
    assert_equal ["Valid"], checks["model"][:invariants]
    @report.explore(:other, initial: { n: 0 }, invariants: { label => ->(**) { true } }) {}
    assert_empty checks["other"][:invariants].first.instance_variables
  end

  def test_exhaustion_rows_snapshot_and_json
    refute @report.passed?
    assert_raises(SpecHike::Error) { @report.verify! }
    @report.exhaustive(:Stock, n: 0..2) { |n:| { Positive: SpecHike.when(n > 0) { n.positive? } } }
    assert_same @report, @report.verify!
    saved = @report.to_h
    assert_raises(FrozenError) { saved[:checks]["Stock"][:invariants]["Positive"].clear }
    @report.exhaustive("Missing", n: [1]) { { Never: SpecHike.when(false) { false } } }
    @report.exhaustive("Wrong", n: [1]) { { Invalid: false } }
    assert_equal 1, saved[:checks].size
    assert_equal "uncovered", checks["Missing"][:status]
    assert_equal 1, checks["Wrong"][:invariants]["Invalid"][:violations]
    assert_match(/Missing, Wrong/, assert_raises(SpecHike::Error) { @report.verify! }.message)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "checks.json")
      @report.write(path)
      json = JSON.parse(File.read(path))
      refute json["passed"]
      assert_equal 2, json.dig("scope", "bounds", "buyers")
      assert_equal 2, json.dig("checks", "Stock", "invariants", "Positive", "applicable")
      assert_equal 3, json.dig("checks", "Stock", "checked")
    end
  end

  def test_rejects_invalid_names_and_records_errors_without_claiming_completion
    assert_raises(ArgumentError) { @report.exhaustive(" ") }
    assert_raises(ArgumentError) { @report.exhaustive(1) }
    assert_raises(SpecHike::Error) { @report.exhaustive(:limit, n: 1..5, limit: 4) { { Hit: true } } }
    assert_equal "error", checks["limit"][:status]
    refute checks["limit"][:complete]
    assert_raises(ArgumentError) { @report.exhaustive("limit") }
    @report.exhaustive("abort", n: [0]) { break }
    assert_equal "incomplete", checks["abort"][:status]
    refute @report.passed?
  end

  def test_rejected_names_fail_the_report_without_overwriting_earlier_evidence
    [:stock, "stock", nil, " ", 1].each do |bad_name|
      report = SpecHike::Report.new
      report.exhaustive(:stock, n: [1]) { { Valid: true } }
      saved = report.to_h
      assert saved[:passed]
      assert_raises(ArgumentError) { report.explore(bad_name) { flunk } }
      refute report.passed?
      assert_raises(SpecHike::Error) { report.verify! }
      data = JSON.parse(JSON.generate(report.to_h))
      refute data["passed"]
      assert data.dig("checks", "stock", "passed")
      assert_equal "explore", data.dig("rejected", 0, "engine")
      assert_equal false, data.dig("rejected", 0, "complete")
      assert_equal false, data.dig("rejected", 0, "passed")
      assert_empty saved[:rejected]
    end
  end

  def test_catching_nested_duplicate_does_not_restore_success
    @report.exhaustive(:one, n: [1]) do
      assert_raises(ArgumentError) { @report.verify(:one) {} }
      { Valid: true }
    end
    refute @report.passed?
    assert_equal "Duplicate check one", @report.to_h[:rejected].first[:error]
    assert_raises(FrozenError) { @report.to_h[:rejected].first[:error].clear }
  end

  def test_model_counts_and_incomplete_counterexample
    options = { initial: { n: 0 }, invariants: { Limit: ->(n:) { n < 2 } }, cover: { Two: ->(n:) { n == 2 } } }
    @report.explore("small", **options, max_states: 2, graph: true) { |step, **| step.call(:Next, { n: 1 }) }
    assert_equal({ "Two" => 0 }, checks["small"][:states_covered])
    assert_equal 2, checks["small"][:limits][:states]
    assert_equal 2, checks["small"][:transitions]
    assert checks["small"][:complete]
    @report.explore("fail", **options) { |step, **| step.call(:Bad, { n: 2 }) }
    assert_equal ["Bad"], checks["fail"][:steps]
    refute checks["fail"][:complete]
    refute_includes checks["fail"], :states_covered
    @report.explore("plain", initial: { n: 1 }, invariants: options[:invariants]) {}
    refute_includes checks["plain"], :transitions
    refute @report.passed?
  end

  def test_tlc_and_graph_comparison
    graph = Stock.check(guard: true, graph: true).graph
    tlc = @report.check("stock", "examples/Stock.tla", config: "examples/safe.cfg", graph: true)
    assert_equal "safe.cfg", checks["stock"][:config]
    assert_equal Digest::SHA256.file(SpecHike::Jar.path).hexdigest, checks["stock"][:tlc_sha256]
    assert @report.compare("same", tlc.graph, graph)
    assert @report.passed?
    refute @report.compare("different", graph, graph.with(transitions: []))
    assert_equal "mismatch", checks["different"][:status]
    refute @report.passed?
    assert_raises(ArgumentError) { @report.compare("bogus", nil, nil) }
  end

  def test_replay_preserves_mismatches
    events = [{ "action" => "Go", "position" => 1 }]
    [1, 0].each do |actual|
      run = lambda do
        @report.replay("position-#{actual}", events) do |replay|
          replay.action(:Go) {}
          replay.observe(:position) { actual }
        end
      end
      actual == 1 ? run.call : assert_raises(SpecHike::StateMismatch, &run)
    end
    assert_equal 1, checks["position-1"][:events]
    assert_equal "SpecHike::StateMismatch", checks["position-0"][:error]
    refute @report.passed?
  end
end
