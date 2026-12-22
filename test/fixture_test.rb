# frozen_string_literal: true

require_relative "test_helper"
require "pathname"

class FixtureTest < Minitest::Test
  Trace = SpecHike::Trace

  def test_events_capture_values_at_observation_time
    history = [{ id: +"a" }]
    first = Trace.event("Buy", history: history)
    history.first[:id] << "b"
    history << { id: "c" }
    assert_equal [{ "id" => "a" }], first.fetch("history")
  end

  def test_snapshot_accepts_keyword_hashes
    assert_equal({ "stock" => 1 }, Trace.snapshot(stock: 1))
  end

  def test_round_trip_json
    Dir.mktmpdir do |dir|
      path = Pathname(dir).join("fixture.json")
      events = [{ action: "Buy", state: [1, true, false, nil, 1.5] }]
      Trace.write(path, events)
      assert_equal [Trace.event("Buy", state: events.first[:state])], Trace.load(path)
      assert_raises(SpecHike::Error) { Trace.write(path, [{}]) }
      assert_equal "Buy", Trace.load(path).first.fetch("action")
      Trace.write(path, [])
      assert_empty Trace.load(path)
    end
  end

  def test_invalid_data_is_not_coerced
    cyclic = []
    cyclic << cyclic
    assert_raises(SpecHike::Error) { Trace.event("Buy", history: cyclic) }
    assert_raises(ArgumentError) { Trace.event(nil) }
    assert_raises(ArgumentError) { Trace.event("Buy", action: "Sell") }
    assert_raises(SpecHike::Error) { Trace.event("Buy", value: 1, "value" => 2) }
    assert_raises(SpecHike::Error) { Trace.event("Buy", nested: { 1 => 2 }) }
    assert_raises(SpecHike::Error) { Trace.event("Buy", value: Object.new) }
    assert_raises(SpecHike::Error) { Trace.event("Buy", value: Float::NAN) }
  end

  def test_invalid_fixtures_provide_context
    Dir.mktmpdir do |dir|
      path = File.join(dir, "bad.json")
      assert_raises(SpecHike::Error) { Trace.load(path) }
      ["{", "{}", "[null]", '[{"action":"   "}]', '[{"action":123}]'].each do |data|
        File.write(path, data)
        error = assert_raises(SpecHike::Error) { Trace.load(path) }
        assert_includes error.message, path
      end
      assert_raises(SpecHike::Error) { Trace.write(dir, []) }
    end
  end
end
