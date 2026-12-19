# frozen_string_literal: true

require_relative "test_helper"

class TraceTest < Minitest::Test
  def check_trace(trace, status: 12)
    Dir.mktmpdir("fake jvm ") do |dir|
      java = File.join(dir, "java")
      File.write(java, <<~SH)
        #!/bin/sh
        echo 'Error: Invariant Nonnegative is violated.'
        cat > trace.json <<'TRACE'
        #{trace}
        TRACE
        exit #{status}
      SH
      File.chmod(0o700, java)
      SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg", java: java)
    end
  end

  def test_missing_completion_marker
    error = assert_raises(SpecHike::Error) { check_trace("{}", status: 0) }
    assert_match(/Unexpected TLC exit/, error.message)
  end

  def test_invalid_json
    error = assert_raises(SpecHike::Error) { check_trace("{") }
    assert_match(/Invalid TLC trace/, error.message)
  end

  def test_disconnected_states
    trace = { counterexample: { action: [], state: [[1, {}], [2, {}]] } }
    error = assert_raises(SpecHike::Error) { check_trace(JSON.generate(trace)) }
    assert_match(/Incomplete TLC counterexample/, error.message)
  end
end
