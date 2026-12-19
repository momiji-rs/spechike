# frozen_string_literal: true

require_relative "test_helper"

class RecorderTest < Minitest::Test
  def test_records_multiple_callbacks_with_independent_state
    queue = []
    recorder = SpecHike::Recorder.new do |r|
      r.observe(:queue) { queue }
      r.observe(:active, set: true) { queue }
    end
    queue << 2
    recorder.record("Reserve", context: { id: 2 })
    queue << 1
    recorder.record("Reserve", context: { id: 1 })

    assert_equal [
      { "action" => "Reserve", "context" => { "id" => 2 }, "queue" => [2], "active" => [2] },
      { "action" => "Reserve", "context" => { "id" => 1 }, "queue" => [2, 1], "active" => [1, 2] }
    ], recorder.events
    assert_equal [2, 1], queue
  end

  def test_rejects_invalid_observers
    recorder = SpecHike::Recorder.new
    assert_raises(ArgumentError) { recorder.observe(:action) { "Buy" } }
    assert_raises(ArgumentError) { recorder.observe(:context) { {} } }
    assert_raises(ArgumentError) { recorder.observe(" ") { 1 } }
    assert_raises(ArgumentError) { recorder.observe(:stock) }
    assert_raises(ArgumentError) { recorder.observe(:stock) { |i:| i } }
    assert_raises(ArgumentError) { recorder.record("Buy", context: 9) }
    recorder.observe(:stock) { 1 }
    assert_raises(ArgumentError) { recorder.observe("stock") { 0 } }
    recorder.record("Buy")
    assert_raises(ArgumentError) { recorder.observe(:orders) { [] } }
  end
end
