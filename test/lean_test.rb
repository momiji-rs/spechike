# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"

class LeanTest < Minitest::Test
  def test_expression_matches_ruby_integer_semantics
    function = SpecHike::Lean.function(:a, :b, body: "(a < b && b != 2) || a == 3 ? -(a + 1_000) : a - b")
    values = [-(10**30), *(-4..4), 10**30]
    values.product(values).each do |a, b|
      expected = (a < b && b != 2) || a == 3 ? -(a + 1_000) : a - b
      assert_equal expected, function.call(a, b)
    end
  end

  def test_checks_names_and_call_shape
    [[], [:result], [:a, :a], ["n"], [:"a b"]].each do |names|
      assert_raises(ArgumentError) { SpecHike::Lean.function(*names, body: "1") }
    end
    function = SpecHike::Lean.function(:n, body: "n")
    [[], [1, 2], [1.0], [nil]].each do |inputs|
      assert_raises(ArgumentError) { function.call(*inputs) }
    end
  end

  def test_rejects_non_integer_ambiguous_or_unsupported_expressions
    ["", "n +", "n.to_f", "n.abs(1)", "n ** n", "m", "result", "012", "n; 1", "raise", "n > true",
     "n ? 1 : 0", "n < 0 ? 0 : false", "n == true ? 1 : 2", "n = 1", "n(1)"].each do |body|
      assert_raises(ArgumentError, body) { SpecHike::Lean.function(:n, body: body) }
    end
  end

  def clamp
    SpecHike::Lean.function(:n, body: "n < 0 ? 0 : n")
  end

  def test_non_string_terms_are_invalid_before_parsing
    [nil, 1, :n, Object.new, ["n"]].each do |value|
      assert_raises(ArgumentError) { SpecHike::Lean.function(:n, body: value) }
      assert_raises(ArgumentError) { clamp.prove(value) }
    end
  end

  def test_refuses_vacuous_or_malformed_proof_obligations
    assert_raises(ArgumentError) { clamp.prove("n == n") }
    assert_raises(ArgumentError) { clamp.prove("result >= 0", timeout: 0) }
    assert_raises(ArgumentError) { clamp.prove("result >= 0", witness: [0]) }
    [nil, [], [0.0], [0, 1], [-1]].each do |witness|
      assert_raises(ArgumentError) { clamp.prove("result == n", given: "n >= 0", witness: witness) }
    end
    assert_raises(ArgumentError) { clamp.prove("result < 0", given: "n < 0 && n > 0", witness: [0]) }
    assert_raises(ArgumentError) { clamp.prove("result < 0", given: "result < 0", witness: [0]) }
    assert_raises(ArgumentError) { clamp.prove("result >= 0; exit") }
    assert_raises(ArgumentError) { SpecHike::Report.new.prove(:fake, Object.new, "result == 0") }
  end

  def test_missing_prover_cannot_pass
    report = SpecHike::Report.new
    error = assert_raises(SpecHike::Error) { report.prove(:check, clamp, "result >= 0", lean: "/missing/lean") }
    assert_match(/Cannot run Lean/, error.message)
    refute report.passed?
    assert_equal "error", report.to_h[:checks]["check"][:status]
  end

  def test_unicode_and_malformed_diagnostics_remain_unproved
    Dir.mktmpdir do |dir|
      tool = File.join(dir, "lean")
      File.binwrite(tool, "#!/bin/sh\necho 'Proof.lean:3:17: error: omega failed ≥ \xFF'\nexit 1\n")
      File.chmod(0o700, tool)
      proof = clamp.prove("result > 0", lean: tool)
      assert_equal :unproved, proof.status
      assert_includes proof.failure_message, "≥ �"
      assert_equal Encoding::UTF_8, proof.failure_message.encoding
    end
  end

  def test_missing_or_malformed_versions_report_the_failed_check
    Dir.mktmpdir do |dir|
      tool = File.join(dir, "lean")
      ["", "SpecHike Lean 4.37", "SpecHike Lean invalid"].each do |version|
        File.write(tool, <<~SH)
          #!/bin/sh
          echo "'specHike' does not depend on any axioms"
          echo "#{version}"
        SH
        File.chmod(0o700, tool)
        error = assert_raises(SpecHike::Error) { clamp.prove("result >= 0", lean: tool) }
        assert_match(/Lean version/, error.message)
      end
    end
  end

  def test_exit_status_zero_alone_is_not_evidence
    Dir.mktmpdir do |dir|
      tool = File.join(dir, "lean")
      ["", "'specHike' depends on axioms: [sorryAx]", "'wrong' does not depend on any axioms",
       "'specHike' depends on axioms: [propext, ]", "'specHike' depends on axioms: [propext, propext]",
       "'specHike' depends on axioms: [propext, extra]", "warning\n'specHike' does not depend on any axioms"].each do |log|
        File.write(tool, "#!/bin/sh\necho \"#{log}\"\necho \"SpecHike Lean 4.37.1\"\n")
        File.chmod(0o700, tool)
        error = assert_raises(SpecHike::Error) { clamp.prove("result >= 0", lean: tool) }
        assert_match(/axiom report/, error.message)
      end
      File.write(tool, "#!/bin/sh\nexit 1\n")
      assert_raises(SpecHike::Error) { clamp.prove("result >= 0", lean: tool) }
      File.write(tool, "#!/bin/sh\nexec sleep 5\n")
      assert_raises(SpecHike::TimeoutError) { clamp.prove("result >= 0", lean: tool, timeout: 0.05) }
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_all_integer_proof
      report = SpecHike::Report.new
      proof = report.prove(:clamp, clamp, "result >= 0")
      assert proof.proved?, proof.failure_message
      assert_same proof, proof.verify!
      assert_nil proof.failure_message
      assert report.passed?
      check = report.to_h[:checks].fetch("clamp")
      assert_equal "lean", check[:engine]
      assert_equal "proved", check[:status]
      assert check[:complete]
      refute check[:guarded]
      assert_includes proof.source, "theorem specHike (x0 : Int)"
    end

    def test_guard_witness_and_conclusion_both_reach_lean
      report = SpecHike::Report.new
      proof = report.prove(:identity, clamp, "result == n", given: "n >= 0", witness: [42])
      assert proof.proved?, proof.failure_message
      assert_includes proof.source, "let x0 : Int := 42;"
      assert report.to_h[:checks]["identity"][:guarded]
      assert_equal :unproved, clamp.prove("result == n").status
      assert_equal :unproved, clamp.prove("result == n", given: "n <= 0", witness: [-1]).status
    end

    def test_regression_outside_the_enumerated_domain
      broken = SpecHike::Lean.function(:n, body: "n == 1_000_000 ? -1 : (n < 0 ? 0 : n)")
      finite = SpecHike.exhaustive(n: -100..100) { |n:| { Nonnegative: broken.call(n) >= 0 } }
      assert finite.passed?
      assert_equal(-1, broken.call(1_000_000))
      report = SpecHike::Report.new
      proof = report.prove(:broken, broken, "result >= 0")
      assert_equal :unproved, proof.status
      refute proof.passed?
      assert_match(/omega/, proof.failure_message)
      assert_same proof, assert_raises(SpecHike::ProofFailure) { proof.verify! }.result
      refute report.passed?
      refute report.to_h[:checks]["broken"][:complete]
    end

    def test_lean_checks_subtraction_order_and_strict_boundaries
      f = SpecHike::Lean.function(:a, :b, body: "a > b ? a - b : 0")
      assert f.prove("result >= 0 && result + b >= a").proved?
      assert f.prove("result != 0", given: "a > b", witness: [0, -2]).proved?
      refute f.prove("result > 0", given: "a >= b", witness: [3, 3]).proved?
      assert f.prove("result == 0 || result == a - b").proved?
    end
  end
end
