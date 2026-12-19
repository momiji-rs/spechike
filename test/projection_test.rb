# frozen_string_literal: true

require_relative "test_helper"

class ProjectionTest < Minitest::Test
  def setup
    before = { "stock" => 1, "buyers" => [2], "queue" => [2] }
    @after = { "stock" => 0, "buyers" => [2, 1], "queue" => [2, 1] }
    step = SpecHike::Step.new("Buy", { "i" => 1 }, before, @after)
    @result = SpecHike::Result.new(:violated, 2, "Stock", [before, @after], [step])
  end

  def test_projects_only_selected_state_and_preserves_context
    trace = @result.trace(:stock, "queue", sets: [:buyers])
    assert_equal [{ "action" => "Buy", "context" => { "i" => 1 }, "stock" => 0,
                    "buyers" => [1, 2], "queue" => [2, 1] }], trace
    assert_equal [2, 1], @after.fetch("buyers")
    trace.first.fetch("queue").clear
    assert_equal [2, 1], @after.fetch("queue")
  end

  def test_explicit_label_replaces_context
    trace = @result.trace(sets: :buyers) { |step| "#{step.name}(#{step.context.fetch("i")})" }
    assert_equal [{ "action" => "Buy(1)", "buyers" => [1, 2] }], trace
    assert_equal [{ "action" => "Buy" }], @result.trace(&:name)
    @result.steps.first.context.clear
    assert_equal [{ "action" => "Buy" }], @result.trace
  end

  def test_no_counterexample_and_initial_violation_are_distinct
    assert_raises(SpecHike::Error) { SpecHike::Result.new(:passed, 3, nil, [], []).trace }
    assert_empty SpecHike::Result.new(:violated, 1, "Stock", [{}], []).trace
  end

  def test_bad_projection
    assert_raises(ArgumentError) { @result.trace(:action) }
    assert_raises(ArgumentError) { @result.trace(sets: :context) }
    assert_raises(ArgumentError) { @result.trace(:stock, sets: ["stock"]) }
    assert_raises(ArgumentError) { @result.trace { "" } }
    error = assert_raises(SpecHike::Error) { @result.trace(:orders) }
    assert_match(/Step 1 Buy missing field orders/, error.message)
    assert_raises(SpecHike::Error) { @result.trace(sets: :stock) }
    @after["buyers"] << "A"
    assert_raises(SpecHike::Error) { @result.trace(sets: :buyers) }
  end
end
