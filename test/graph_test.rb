# frozen_string_literal: true

require_relative "test_helper"

class GraphTest < Minitest::Test
  VERTICES = (0...4).to_a.freeze
  EDGES = VERTICES.permutation(2).to_a.freeze
  GOALS = VERTICES.to_h { |target| [target.to_s, ->(vertex:) { vertex == target }] }.freeze

  def test_reachability_and_shortest_paths_on_every_four_vertex_graph_without_self_loops
    (1 << EDGES.size).times do |mask|
      graph = VERTICES.map { [] }
      EDGES.each_with_index { |(from, to), bit| graph[from] << to if mask[bit] == 1 }
      distances = floyd_warshall(graph).first
      coverage = check_graph(graph, distances)
      VERTICES.each do |target|
        goal = coverage.fetch(target.to_s)
        result = SpecHike.explore(
          initial: { vertex: 0 },
          invariants: { Avoid: ->(vertex:) { vertex != target } }
        ) do |step, vertex:|
          graph[vertex].each { |to| step.call(:Move, { vertex: to }) }
        end

        message = "graph #{graph.inspect}, target #{target}"
        if distances[target].infinite?
          assert_nil goal.steps, message
          assert_equal 0, goal.count, message
          assert result.passed?, message
          assert_equal distances.count(&:finite?), result.distinct_states, message
        else
          assert_equal 1, goal.count, message
          assert_equal distances[target], goal.steps.size, message
          assert_equal result.steps, goal.steps, message
          assert result.violated?, message
          assert_equal distances[target], result.steps.size, message
          path = result.states.map { |state| state.fetch("vertex") }
          assert_equal [0, target], [path.first, path.last], message
          assert path.each_cons(2).all? { |from, to| graph[from].include?(to) }, message
        end
      end
    end
  end

  private

  def check_graph(graph, distances)
    result = SpecHike.explore(initial: { vertex: 0 }, invariants: { Valid: ->(vertex:) { VERTICES.include?(vertex) } },
                              graph: true, cover: GOALS,
                              cover_transitions: { Return: ->(edge) { edge.after["vertex"].zero? } }) do |step, vertex:|
      graph[vertex].each { |to| step.call(:Move, { vertex: to }) }
    end
    expected = EDGES.select { |from, to| distances[from].finite? && graph[from].include?(to) }
    actual = result.graph.transitions.map { |edge| [edge.before["vertex"], edge.after["vertex"]] }
    assert_equal expected.sort, actual.sort, graph.inspect
    returns = expected.select { |_, to| to.zero? }
    goal = result.transition_coverage.fetch("Return")
    assert_equal returns.size, goal.count, graph.inspect
    if returns.empty?
      assert_nil goal.steps
    else
      assert_equal returns.map { |from, _| distances[from] + 1 }.min, goal.steps.size, graph.inspect
    end
    assert_equal distances.all?(&:finite?) && returns.any?, result.passed?, graph.inspect
    result.coverage
  end

  def floyd_warshall(graph)
    distance = graph.map { |edges| VERTICES.map { |v| edges.include?(v) ? 1 : Float::INFINITY } }
    VERTICES.each { |i| distance[i][i] = 0 }
    VERTICES.each do |via|
      VERTICES.each do |i|
        VERTICES.each do |j|
          distance[i][j] = [distance[i][j], distance[i][via] + distance[via][j]].min
        end
      end
    end
    distance
  end
end
