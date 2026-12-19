# frozen_string_literal: true

require_relative "test_helper"

class SpecHikeTest < Minitest::Test
  MODEL = File.expand_path("../examples/Stock.tla", __dir__)
  SAFE = File.expand_path("../examples/safe.cfg", __dir__)
  UNSAFE = File.expand_path("../examples/unsafe.cfg", __dir__)

  def test_complete_check
    result = SpecHike.check(MODEL, config: SAFE)
    assert result.passed?
    assert_same result, result.verify!
    assert_equal 3, result.distinct_states
    assert_empty result.steps
    assert_raises(SpecHike::Error) { result.replay }
  end

  def test_violation_and_replay
    result = SpecHike.check(MODEL, config: UNSAFE)
    assert result.violated?
    assert_equal "Nonnegative", result.invariant
    assert_equal [1, 0, -1], result.states.map { |s| s.fetch("stock") }
    assert_equal %w[Buy Buy], result.replay.map(&:name)
    assert_equal [1, 2], result.steps.map { |s| s.context.fetch("i") }.sort
    assert_equal result.states.each_cons(2).to_a, result.steps.map { |s| [s.before, s.after] }
    error = assert_raises(SpecHike::Violation) { result.verify! }
    assert_same result, error.result
    assert_equal "Buy", JSON.parse(JSON.generate(result.to_h)).fetch("steps").first.fetch("name")
  end

  def test_invalid_spec_is_an_execution_error
    Dir.mktmpdir do |dir|
      bad = File.join(dir, "Bad.tla")
      File.write(bad, "not a TLA+ module")
      error = assert_raises(SpecHike::Error) { SpecHike.check(bad, config: SAFE) }
      assert_match(/Unexpected TLC exit/, error.message)
      assert_equal ["Bad.tla"], Dir.children(dir)
    end
  end

  def test_violation_in_the_initial_state
    Dir.mktmpdir do |dir|
      model = File.join(dir, "Stock.tla")
      File.write(model, File.read(MODEL).sub("stock = 1", "stock = -1"))
      result = SpecHike.check(model, config: SAFE)
      assert result.violated?
      assert_equal "Nonnegative", result.invariant
      assert_empty result.steps
      scenario = result.scenario(:stock)
      assert_empty scenario.events
      assert_empty SpecHike.replay(scenario) { |r| r.observe(:stock) { -1 } }
      assert_raises(SpecHike::StateMismatch) do
        SpecHike.replay(scenario) { |r| r.observe(:stock) { 1 } }
      end
      assert_equal(-1, result.states.first.fetch("stock"))
      assert_match(/initial state/, assert_raises(SpecHike::Violation) { result.verify! }.message)
    end
  end

  def test_refund_bounds_and_parameterless_actions
    model = File.expand_path("../examples/Refund.tla", __dir__)
    original = SpecHike.check(model, config: File.expand_path("../examples/original.cfg", __dir__))
    assert original.violated?
    assert_includes %w[WithinBalance Conserved], original.invariant
    assert_equal Array.new(5, "Allocate"), original.steps.map(&:name)
    assert_empty original.steps.first.context

    corrected = SpecHike.check(model, config: File.expand_path("../examples/bounded.cfg", __dir__))
    assert corrected.passed?
    assert_equal 8748, corrected.distinct_states
  end

  def test_invalid_options
    assert_raises(ArgumentError) { SpecHike.check(MODEL, config: SAFE, timeout: 0) }
    assert_raises(ArgumentError) { SpecHike.check(MODEL, config: SAFE, timeout: Float::INFINITY) }
    assert_raises(SpecHike::Error) { SpecHike.check("bad-name.tla", config: SAFE) }
    assert_raises(SpecHike::Error) { SpecHike.check("Absent.tla", config: SAFE) }
  end

  def test_timeout
    assert_raises(SpecHike::TimeoutError) { SpecHike.check(MODEL, config: SAFE, timeout: 0.001) }
  end

  def test_missing_java
    error = assert_raises(SpecHike::Error) { SpecHike.check(MODEL, config: SAFE, java: "/missing/jvm") }
    assert_match(/Cannot run TLC/, error.message)
  end

  def test_rejects_corrupt_jar
    error = assert_raises(SpecHike::Error) { SpecHike.check(MODEL, config: SAFE, jar: MODEL) }
    assert_match(/SHA-256/, error.message)
  end
end
