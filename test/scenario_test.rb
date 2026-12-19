# frozen_string_literal: true

require_relative "test_helper"
require "pathname"

class ScenarioTest < Minitest::Test
  Scenario = SpecHike::Scenario

  def setup
    @initial = { "queue" => [2, 1], "members" => [2, 1] }
    after = { "queue" => [1], "members" => [1] }
    step = SpecHike::Step.new("Take", { "id" => 2 }, @initial, after)
    @result = SpecHike::Result.new(:violated, 2, "Full", [@initial, after], [step])
    @scenario = @result.scenario(:queue, sets: :members)
  end

  def test_projects_initial_and_events_with_the_same_rules
    assert_equal "Full", @scenario.invariant
    assert_equal({ "queue" => [2, 1], "members" => [1, 2] }, @scenario.initial)
    assert_equal @result.trace(:queue, sets: :members), @scenario.events
    assert_equal [{ "action" => "Take(2)", "queue" => [1] }],
                 @result.scenario(:queue) { |s| "#{s.name}(#{s.context.fetch("id")})" }.events
    assert_equal [2, 1], @initial["members"]
    assert_raises(FrozenError) { @scenario.initial["queue"].clear }
    assert_raises(FrozenError) { @scenario.events.first.fetch("context").clear }
    @initial["queue"].clear
    assert_equal [2, 1], @scenario.initial["queue"]
  end

  def test_rejects_empty_or_inconsistent_projections
    assert_raises(SpecHike::Error) { @result.scenario }
    assert_raises(SpecHike::Error) { SpecHike::Result.new(:passed, 2, nil, [], []).scenario(:queue) }
    @initial.delete("queue")
    error = assert_raises(SpecHike::Error) { @result.scenario(:queue) }
    assert_match(/Initial state missing field queue/, error.message)
  end

  def test_fixture_round_trip_and_setup_before_the_first_action
    Dir.mktmpdir do |dir|
      path = Pathname(dir).join("example.json")
      @scenario.write(path)
      assert_equal @scenario, Scenario.load(path)
      assert_raises(SpecHike::Error) { SpecHike::Trace.load(path) }

      queue = nil
      seen = []
      events = SpecHike.replay(path) do |r|
        r.initial { |state| queue = state.fetch("queue") }
        r.action(:Take) { |id:| assert_equal id, queue.shift }
        r.observe(:queue) { seen << queue.dup; queue }
        r.observe(:members, set: true) { queue }
      end
      assert_equal [[2, 1], [1]], seen
      assert_equal @scenario.events, events
    end
  end

  def test_setup_cannot_change_the_expected_initial_state
    queue = nil
    error = assert_raises(SpecHike::StateMismatch) do
      SpecHike.replay(@scenario) do |r|
        r.initial { |state| queue = state.fetch("queue").reverse! }
        r.action(:Take) { |id:| flunk "dispatched #{id}" }
        r.observe(:queue) { queue }
        r.observe(:members, set: true) { queue }
      end
    end
    assert_equal [0, nil, "queue", [2, 1], [1, 2]], [error.step, error.action, error.field, error.expected, error.actual]
    assert_equal "initial state queue expected [2, 1], got [1, 2]", error.message
    assert_equal [2, 1], @scenario.initial["queue"]
  end

  def test_preflight_checks_later_steps_and_fields_before_setup
    bad = @scenario.with(events: @scenario.events + [@scenario.events.first.merge("context" => {})])
    error = assert_raises(SpecHike::Error) do
      SpecHike.replay(bad) do |r|
        r.initial { flunk "setup ran before keyword validation" }
        r.action(:Take) { |id:| flunk "dispatched #{id}" }
        r.observe(:queue) { flunk }
        r.observe(:members) { flunk }
      end
    end
    assert_match(/step 2 Take missing keywords/, error.message)

    error = assert_raises(SpecHike::Error) do
      SpecHike.replay(@scenario) do |r|
        r.initial { flunk "setup ran without an observer for members" }
        r.observe(:queue) { flunk }
      end
    end
    assert_match(/initial state has fields/, error.message)
  end

  def test_observers_cannot_rewrite_an_earlier_initial_observation
    buffer = [1, 2]
    error = assert_raises(SpecHike::StateMismatch) do
      SpecHike.replay(@scenario) do |r|
        r.action(:Take) { |id:| flunk "dispatched #{id}" }
        r.observe(:queue) { buffer }
        r.observe(:members, set: true) { buffer.reverse! }
      end
    end
    assert_equal [0, "queue", [1, 2]], [error.step, error.field, error.actual]
  end

  def test_setup_registration
    assert_raises(ArgumentError) { SpecHike.replay(@scenario) { |r| r.initial } }
    assert_raises(ArgumentError) do
      SpecHike.replay(@scenario) do |r|
        r.initial { flunk }
        r.initial { flunk }
      end
    end
    assert_raises(SpecHike::Error) { SpecHike.replay(@scenario.events) { |r| r.initial { flunk } } }
  end

  def test_malformed_fixtures_fail_before_registration
    Dir.mktmpdir do |dir|
      path = File.join(dir, "broken.json")
      [
        {}, @scenario.to_h.merge(extra: true), @scenario.to_h.merge(invariant: " "),
        @scenario.to_h.merge(initial: []), @scenario.to_h.merge(initial: { action: "Buy" }, events: []),
        @scenario.to_h.merge(initial: { context: {} }, events: []),
        @scenario.to_h.merge(initial: { " " => 1 }, events: []),
        @scenario.to_h.merge(events: [{ action: "Take", queue: [] }]),
        @scenario.to_h.merge(events: [{ action: "Take", queue: [], members: [], context: nil }])
      ].each do |document|
        File.write(path, JSON.generate(document))
        error = assert_raises(SpecHike::Error) { SpecHike.replay(path) { flunk } }
        assert_includes error.message, path
      end
      assert_raises(SpecHike::Error) { @scenario.write(dir) }
      File.write(path, "[]")
      assert_raises(SpecHike::Error) { Scenario.load(path) }
    end
  end
end
