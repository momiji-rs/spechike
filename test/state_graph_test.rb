# frozen_string_literal: true

require_relative "test_helper"
require_relative "../examples/stock"
require "spechike/rspec"

class StateGraphTest < Minitest::Test
  include RSpec::Matchers

  def graph(start: 0, edges: [])
    SpecHike.explore(initial: { n: start }, invariants: { Valid: ->(n:) { n >= 0 } }, graph: true) do |step, n:|
      edges.each do |from, name, id, to|
        step.call(name, { n: to }, id: id) if n == from
      end
    end.graph
  end

  def mismatch(expected, actual)
    assert_raises(RSpec::Expectations::ExpectationNotMetError) do
      expect(actual).to match_state_graph(expected)
    end.message
  end

  def test_cycles_parallel_edges_and_converging_paths
    edges = [[0, :Go, 1, 1], [0, :Go, 2, 1], [0, :Run, 1, 1], [0, :Go, 1, 2],
             [1, :Stay, 1, 1], [1, :Go, 1, 2], [2, :Back, 2, 0]]
    result = graph(edges: edges + edges)
    assert_equal Set[{ "n" => 0 }], result.initial_states
    assert_equal 3, result.states.size
    assert_equal edges.to_set, result.transitions.map { |e| [e.before["n"], e.name.to_sym, e.context["id"], e.after["n"]] }.to_set
    expect(result).to match_state_graph(graph(edges: edges.reverse))
    assert_match(/3 states, 7 transitions/, result.inspect)
  end

  def test_same_states_and_counts_with_a_wrong_target
    common = [[0, :Go, 1, 1], [0, :Go, 1, 2], [1, :Finish, 7, 0]]
    expected = graph(edges: common + [[1, :Finish, 7, 2]])
    actual = graph(edges: common + [[1, :Finish, 7, 1]])
    refute match_state_graph(expected).matches?(actual)
    message = mismatch(expected, actual)
    assert_match(/Finish.*id.*7.*from.*n.*1/, message)
    assert_match(/expected target.*n.*2.*got.*n.*1/, message)
  end

  def test_changed_initial_state_or_label
    cycle = [[0, :Go, 1, 1], [1, :Back, 2, 0]]
    expected = graph(edges: cycle)
    assert_match(/missing initial states.*0.*unexpected initial states.*1/m,
                 mismatch(expected, graph(start: 1, edges: cycle)))
    message = mismatch(expected, graph(edges: [cycle.first, [1, :Back, 3, 0]]))
    assert_match(/missing transitions.*Back.*2/, message)
    assert_match(/unexpected transitions.*Back.*3/, message)
    assert_match(/missing states.*1/, mismatch(expected, graph))
    assert_match(/unexpected states.*1/, mismatch(graph, expected))
    assert_raises(ArgumentError) { expect(nil).not_to match_state_graph(expected) }
    assert_raises(ArgumentError) { expect(expected).to match_state_graph(nil) }
  end

  def test_isolated_initial_state
    isolated = graph
    assert_equal Set[{ "n" => 0 }], isolated.states
    assert_empty isolated.transitions
  end

  def test_tlc_and_ruby_agree_including_explicit_self_loops
    result = SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg", graph: true)
    native = Stock.check(guard: true, graph: true)
    assert_equal native.graph, result.graph
    [native, result].each do |run|
      assert_equal Stock.check(guard: true).to_h, run.to_h
      g = run.graph
      assert_equal 3, g.transitions.count { |edge| edge.before == edge.after && edge.name == "Idle" }
      assert_equal 5, g.transitions.size
      assert_raises(FrozenError) { g.states.clear }
      assert_raises(FrozenError) { g.initial_states.clear }
      assert_raises(FrozenError) { g.transitions.clear }
      buy = g.transitions.detect { |edge| edge.name == "Buy" }
      assert_raises(FrozenError) { buy.after["orders"] << 42 }
      assert_raises(FrozenError) { buy.context["i"] = 2 }
      assert_raises(FrozenError) { buy.name.clear }
    end
  end

  def test_tlc_preserves_multiple_initial_states_and_parallel_actions
    Dir.mktmpdir do |dir|
      model = File.join(dir, "Switch.tla")
      config = File.join(dir, "switch.cfg")
      File.write(model, <<~'TLA')
        ---- MODULE Switch ----
        EXTENDS Naturals
        VARIABLE n
        Init == n \in 0..1
        Flip(id) == /\ id \in 1..2
                   /\ n' = 1 - n
        Next == \E id \in 1..2 : Flip(id)
        ====
      TLA
      File.write(config, "INIT Init\nNEXT Next\n")
      result = SpecHike.check(model, config: config, graph: true).graph
      assert_equal Set[{ "n" => 0 }, { "n" => 1 }], result.initial_states
      expected = graph(edges: [[0, :Flip, 1, 1], [0, :Flip, 2, 1], [1, :Flip, 1, 0], [1, :Flip, 2, 0]])
      assert_equal expected.transitions, result.transitions
    end
  end

  def test_liveness_stutters_do_not_create_initial_states_or_hide_explicit_loops
    Dir.mktmpdir do |dir|
      FileUtils.cp("examples/Stock.tla", dir)
      model = File.join(dir, "StableStock.tla")
      config = File.join(dir, "stable.cfg")
      File.write(model, <<~TLA)
        ---- MODULE StableStock ----
        EXTENDS Stock
        Stable == <>[]Nonnegative
        ====
      TLA
      File.write(config, File.read("examples/safe.cfg") + "PROPERTY Stable\n")
      graph = SpecHike.check(model, config: config, graph: true).graph
      assert_equal Set[{ "stock" => 1, "orders" => [] }], graph.initial_states
      assert_equal Stock.check(guard: true, graph: true).graph, graph
    end
  end

  def test_marshal_preserves_an_ordinary_result_without_capture
    result = Stock.check(guard: true)
    copy = Marshal.load(Marshal.dump(result))
    assert_equal result, copy
    assert_raises(SpecHike::Error) { copy.graph }
  end

  def test_marshal_preserves_counterexample_replay
    [false, true].each do |capture|
      result = Stock.check(guard: false, graph: capture)
      copy = Marshal.load(Marshal.dump(result))
      assert_equal result, copy
      assert_equal %w[Buy Buy], copy.replay.map(&:name)
      assert_raises(SpecHike::Error) { copy.graph }
    end
  end

  def test_marshal_preserves_the_captured_graph_and_its_immutable_snapshots
    result = Stock.check(guard: true, graph: true)
    copy = Marshal.load(Marshal.dump(result))
    assert_equal result.graph, copy.graph
    assert_equal result.to_h, copy.to_h
    assert_same copy.graph, copy.with(status: :passed).graph
    assert_raises(FrozenError) { copy.graph.transitions.clear }
    buy = copy.graph.transitions.detect { |edge| edge.name == "Buy" }
    assert_raises(FrozenError) { buy.after["orders"] << 42 }
    assert_raises(FrozenError) { buy.context["i"] = 3 }
    assert_raises(FrozenError) { buy.name.clear }
  end

  def test_standalone_graph_stays_immutable_as_a_hash_key_after_marshal
    original = Stock.check(guard: true, graph: true).graph
    copy = Marshal.load(Marshal.dump(original))
    index = { copy => :found }
    assert_raises(FrozenError) { copy.initial_states.clear }
    assert_raises(FrozenError) { copy.states.clear }
    assert_raises(FrozenError) { copy.transitions.clear }
    assert_raises(FrozenError) { copy.states.first.fetch("orders") << 3 }
    assert_equal :found, index[original]
  end

  def test_captured_result_equality_includes_transitions
    first = SpecHike::Result.passed(1, graph: graph(edges: [[0, :Stay, 1, 0]]))
    second = SpecHike::Result.passed(1, graph: graph(edges: [[0, :Stay, 2, 0]]))
    copy = Marshal.load(Marshal.dump(first))
    assert_equal first.to_h, second.to_h
    refute_equal first, second
    refute first.eql?(second)
    assert_equal first, copy
    assert_equal first.hash, copy.hash
    index = { first => :first, second => :second }
    assert_equal :first, index[copy]
    assert_equal :second, index[second]
  end

  def test_result_with_only_accepts_declared_fields
    result = Stock.check(guard: true, graph: true)
    assert_raises(ArgumentError) { result.with(graph: []) }
    assert_raises(ArgumentError) { result.with(undeclared: true) }
    assert_raises(ArgumentError) { SpecHike::Result.passed(1, graph: []) }
    assert_same result.graph, result.with(status: :passed).graph
  end

  def test_graph_snapshots_caller_owned_sets_and_shared_transition_endpoints
    state = { "orders" => [1] }
    action = +"Buy"
    context = { "ids" => [1] }
    edge = SpecHike::Step.new(action, context, state, state)
    initial = Set[state]
    states = Set[state]
    transitions = Set[edge]
    captured = SpecHike::StateGraph.new(initial, states, transitions)
    key = { captured => :found }

    initial.clear
    states.clear
    transitions.clear
    state["orders"] << 2
    context["ids"] << 3
    action.replace("Return")

    node = captured.states.first
    step = captured.transitions.first
    assert_equal({ "orders" => [1] }, node)
    assert_same node, captured.initial_states.first
    assert_same node, step.before
    assert_same node, step.after
    assert_equal "Buy", step.name
    assert_equal({ "ids" => [1] }, step.context)
    assert_raises(FrozenError) { step.context["ids"].clear }
    assert_equal :found, key[captured]
  end

  def test_graph_capture_leaves_model_string_metadata_mutable
    metadata = []
    label = +"Waiting"
    label.instance_variable_set(:@metadata, metadata)
    result = SpecHike.explore(initial: { phase: label }, invariants: { Valid: ->(**) { true } }, graph: true) do |step, **state|
      step.call(label, state, phase: label)
    end

    metadata << :updated
    label.replace("Done")
    step = result.graph.transitions.first
    assert_equal "Waiting", step.name
    assert_equal "Waiting", step.before["phase"]
    assert_equal "Waiting", step.context["phase"]
    assert Ractor.shareable?(result.graph)
  end

  def test_graph_with_keeps_nested_states_immutable
    states = Set[{ "orders" => [1] }]
    copy = graph.with(initial_states: states, states: states)
    assert_same copy, copy.with
    orders = states.first.fetch("orders")
    states.clear
    orders << 3
    assert_same copy.initial_states.first, copy.states.first
    assert_raises(FrozenError) { copy.states.first.fetch("orders") << 2 }
    assert_includes copy.initial_states, { "orders" => [1] }
  end

  def test_result_with_preserves_graph_without_adding_it_to_serialized_fields
    result = Stock.check(guard: true, graph: true)
    copy = result.with(status: :passed)
    assert_same result.graph, copy.graph
    assert_equal result.to_h, copy.to_h
    refute_includes copy.to_h, :graph
    assert_same result, result.with
    assert_raises(SpecHike::Error) { Stock.check(guard: true).with(status: :passed).graph }
  end

  def test_result_with_retains_counterexample_steps_as_objects
    result = Stock.check(guard: false)
    copy = result.with(invariant: "Renamed")
    assert_equal "Renamed", copy.invariant
    assert_equal %w[Buy Buy], copy.replay.map(&:name)
    assert_raises(ArgumentError) { result.with(unknown: true) }
  end

  def test_tlc_graph_uses_final_statistics_after_progress_reports
    Dir.mktmpdir do |dir|
      java = File.join(dir, "java")
      File.write(java, <<~SH)
        #!/bin/sh
        echo 'Progress(1) at 2026-01-01 12:00:00: 2 states generated, 2 distinct states found, 1 states left on queue.'
        echo 'Model checking completed. No error has been found.'
        echo '3 states generated, 3 distinct states found, 0 states left on queue.'
        cat > graph.ndjson <<'GRAPH'
        [10,{"n":0}]
        [10,{"name":"Move"},11,{"n":1}]
        [11,{"name":"Move"},12,{"n":2}]
        3
        GRAPH
      SH
      File.chmod(0o700, java)
      result = SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg", java: java, graph: true)
      assert_equal 3, result.distinct_states
      assert_equal 3, result.graph.states.size
    end
  end

  def test_tlc_early_exit_cannot_expose_a_partial_graph
    Dir.mktmpdir do |dir|
      model = File.join(dir, "Early.tla")
      config = File.join(dir, "early.cfg")
      File.write(model, <<~TLA)
        ---- MODULE Early ----
        EXTENDS Naturals, TLC
        VARIABLE n
        Init == n = 0
        Next == n' = (n + 1) % 100
        Stop == IF n = 1 THEN TLCSet("exit", TRUE) ELSE TRUE
        ====
      TLA
      File.write(config, "INIT Init\nNEXT Next\nINVARIANT Stop\n")
      error = assert_raises(SpecHike::Error) { SpecHike.check(model, config: config, graph: true) }
      assert_match(/Incomplete TLC graph.*queue/, error.message)
      report = SpecHike::Report.new
      assert_raises(SpecHike::Error) { report.check("early exit", model, config: config) }
      refute report.passed?
      refute report.to_h[:checks]["early exit"][:complete]
    end
  end

  def test_tlc_graph_rejects_state_reductions
    with_node_model("") do |model, config|
      graph = SpecHike.check(model, config: config, graph: true).graph
      assert_equal 2, graph.initial_states.size
      assert_equal 2, graph.transitions.size
    end

    ["VIEW Projection", "SYMMETRY Sym"].each do |setting|
      with_node_model(setting) do |model, config|
        assert_equal 1, SpecHike.check(model, config: config).distinct_states
        error = assert_raises(SpecHike::Error) { SpecHike.check(model, config: config, graph: true) }
        assert_includes error.message, "Graph capture requires disabling VIEW and SYMMETRY"
      end
    end
  end

  def test_tlc_constraint_can_exclude_all_initial_states
    with_node_model("CONSTRAINT ExcludeAll") do |model, config|
      result = SpecHike.check(model, config: config, graph: true)
      assert result.passed?
      assert_equal 0, result.distinct_states
      assert_empty result.graph.initial_states
      assert_empty result.graph.states
      assert_empty result.graph.transitions
    end
  end

  def test_tlc_distinguishes_ambiguous_json_from_an_incomplete_stream
    Dir.mktmpdir do |dir|
      model = File.join(dir, "Ambiguous.tla")
      config = File.join(dir, "ambiguous.cfg")
      File.write(model, <<~'TLA')
        ---- MODULE Ambiguous ----
        VARIABLE n
        Init == n = {1, 2} \/ n = <<1, 2>>
        Next == UNCHANGED n
        ====
      TLA
      File.write(config, "INIT Init\nNEXT Next\n")
      assert_equal 2, SpecHike.check(model, config: config).distinct_states
      error = assert_raises(SpecHike::Error) { SpecHike.check(model, config: config, graph: true) }
      assert_match(/distinct TLC states share a JSON representation/, error.message)
    end
  end

  def test_requires_opt_in_and_a_completed_search
    assert_match(/graph: true/, assert_raises(SpecHike::Error) { Stock.check(guard: true).graph }.message)
    violation = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg", graph: true)
    [violation, Stock.check(guard: false, graph: true)].each do |run|
      assert_equal %w[Buy Buy], run.steps.map(&:name)
      assert_match(/violation/, assert_raises(SpecHike::Error) { run.graph }.message)
    end
  end

  def test_rejects_incomplete_or_malformed_tlc_graphs
    Dir.mktmpdir do |dir|
      path = File.join(dir, "graph.ndjson")
      File.write(path, "")
      assert_raises(SpecHike::Error) { SpecHike::StateGraph.read_tlc(path, 0) }
      start = '[10,{"n":0}]'
      edge = '[10,{"name":"Stay"},10,{"n":0}]'
      [[start], [start, edge, 3], [start, 1, edge], [start, "{", 2], [start, "null", 2],
       [edge, 1], [start, edge.sub("Stay", ""), 2], [start, edge.sub('{"name"', '{"context":1,"name"'), 2],
       [start, '[11,{"n":1}]', 2], [start, '[10,{"n":1}]', 2]].each do |lines|
        File.write(path, lines.join("\n"))
        assert_raises(SpecHike::Error, lines.inspect) { SpecHike::StateGraph.read_tlc(path, 1) }
      end
    end
  end

  private

  def with_node_model(setting)
    Dir.mktmpdir do |dir|
      model = File.join(dir, "Nodes.tla")
      config = File.join(dir, "nodes.cfg")
      File.write(model, <<~'TLA')
        ---- MODULE Nodes ----
        EXTENDS TLC
        CONSTANT Members
        VARIABLE n
        Init == n \in Members
        Idle == UNCHANGED n
        Projection == 0
        Sym == Permutations(Members)
        ExcludeAll == n \notin Members
        ====
      TLA
      File.write(config, "CONSTANT Members = {a, b}\nINIT Init\nNEXT Idle\n#{setting}\n")
      yield model, config
    end
  end
end
