# frozen_string_literal: true

require_relative "test_helper"
require "open3"

class ExhaustiveTest < Minitest::Test
  def test_checks_the_cartesian_product_in_declared_order
    visited = []
    result = SpecHike.exhaustive(size: 1...3, color: [:red, :blue].each, limit: 4) do |size:, color:|
      visited << [size, color]
      { positive: size.positive? }
    end

    assert_equal [[1, :red], [1, :blue], [2, :red], [2, :blue]], visited
    assert_equal 4, result.checked
    assert_equal 0, result.failed_cases
    assert_empty result.violations
    assert_empty result.counterexamples
    assert result.passed?
    refute result.violated?
    assert_nil result.failure_message
    assert_same result, result.verify!
  end

  def test_dependent_domains_allow_empty_branches_and_use_all_earlier_inputs
    seen = []
    charges = ->(price:, units:) { 1..(price * units) }
    result = SpecHike.exhaustive(price: 0..1, units: [1, 2], charge: charges) do |price:, units:, charge:|
      seen << [price, units, charge]
      { covered: charge <= price * units }
    end

    assert_equal [[1, 1, 1], [1, 2, 1], [1, 2, 2]], seen
    assert_equal 3, result.checked
    assert result.passed?
  end

  def test_counts_failing_cases_once_and_retains_each_first_witness
    properties = lambda do |x:|
      { positive: x.positive?, "Odd" => x.odd? }
    end
    result = SpecHike.exhaustive(x: -1..2, &properties)

    assert result.violated?
    assert_equal 4, result.checked
    assert_equal 3, result.failed_cases
    assert_equal({ "positive" => 2, "Odd" => 2 }, result.violations)
    assert_equal({ "positive" => { x: -1 }, "Odd" => { x: 0 } }, result.counterexamples)
    refute properties.call(**result.counterexamples.fetch("Odd")).fetch("Odd")
    error = assert_raises(SpecHike::Violation) { result.verify! }
    assert_same result, error.result
    assert_includes error.message, "positive violated"
    assert_includes error.message, "x"
    assert_includes error.message, "-1"
    assert_includes error.message, "3/4 cases failed"
  end

  def test_snapshots_reused_values_when_yielded_and_keeps_originals_mutable
    buffer = { tags: [+"one"] }
    inputs = Enumerator.new do |out|
      out << buffer
      buffer[:tags].first.replace("two")
      out << buffer
    end
    seen = []
    result = SpecHike.exhaustive(row: inputs) do |row:|
      seen << row.fetch(:tags).first
      { empty: row.fetch(:tags).empty? }
    end
    buffer[:tags].clear
    assert_equal %w[one two], seen
    example = result.counterexamples.fetch("empty")
    assert_equal ["one"], example[:row][:tags]
    assert_raises(FrozenError) { example[:row][:tags].first.clear }
    assert_raises(FrozenError) { example.clear }
    assert_raises(FrozenError) { result.violations.clear }
    assert_raises(FrozenError) { result.counterexamples.clear }
  end

  def test_snapshots_shared_subtrees_once_per_depth_and_yield
    leaf = { tags: [+"old"] }
    tree = leaf
    12.times { tree = [tree, tree] }
    inputs = Enumerator.new do |out|
      out << tree
      leaf[:tags].first.replace("new")
      out << tree
    end
    seen = []
    SpecHike.exhaustive(tree: inputs) do |tree:|
      12.times do
        assert_same tree.first, tree.last
        tree = tree.first
      end
      seen << tree[:tags].first
      { ok: true }
    end
    assert_equal %w[old new], seen
  end

  def test_reusing_a_shallow_copy_cannot_bypass_the_depth_limit
    shared = [[0]]
    nested = shared
    99.times { nested = [nested] }
    assert_raises(ArgumentError) { SpecHike.exhaustive(x: [[shared, nested]]) { flunk } }
  end

  def test_large_witness_diagnostics_are_bounded
    tree = []
    12.times { tree = [tree, tree] }
    result = SpecHike.exhaustive(tree: [tree], limit: 1) { { ok: false } }
    error = assert_raises(SpecHike::Violation) { result.verify! }
    assert_operator error.message.size, :<, 200
    assert_equal 2, result.counterexamples["ok"][:tree].size
    error = assert_raises(ArgumentError) { SpecHike.exhaustive(tree: [tree]) { nil } }
    assert_operator error.message.size, :<, 200
  end

  def test_diagnostics_budget_scalar_bytes_across_the_input
    inputs = ["x" * 20_000, ("x" * 20_000).to_sym, 1 << 20_000, ["y" * 300, "z" * 300]]
    inputs.each do |input|
      result = SpecHike.exhaustive(item: [input]) { { ok: false } }
      error = assert_raises(SpecHike::Violation) { result.verify! }
      assert_operator error.message.bytesize, :<, 200
      assert_equal input, result.counterexamples.fetch("ok")[:item]
    end
  end

  def test_missing_keys_use_the_original_hash_default
    counts = Hash.new(0)
    counts[:present] = 3
    result = SpecHike.exhaustive(counts: [counts]) do |counts:|
      { Nonzero: counts[:missing] != 0, Present: counts[:present] == 3 }
    end

    assert_equal({ "Nonzero" => 1 }, result.violations)
    assert_equal 0, result.counterexamples.fetch("Nonzero").fetch(:counts)[:other]
  end

  def test_snapshots_mutable_defaults_without_freezing_the_source
    defaults = { tags: [+"new"] }
    result = SpecHike.exhaustive(row: [Hash.new(defaults)]) { { ok: false } }
    defaults[:tags].first.clear
    copy = result.counterexamples.fetch("ok").fetch(:row)
    assert_equal ["new"], copy[:missing][:tags]
    assert_raises(FrozenError) { copy[:missing][:tags].first.clear }
  end

  def test_rejects_hash_behavior_that_cannot_be_copied
    cyclic = {}
    cyclic.default = cyclic
    [Hash.new { flunk }, {}.compare_by_identity, Class.new(Hash).new, cyclic].each do |hash|
      assert_raises(ArgumentError) { SpecHike.exhaustive(row: [hash]) { flunk } }
    end
  end

  def test_keeps_duplicates_and_falsy_values_as_inputs
    result = SpecHike.exhaustive(flag: [nil, false, true, true]) do |flag:|
      { set: !flag.nil?, enabled: flag == true }
    end
    assert_equal 4, result.checked
    assert_equal 2, result.failed_cases
    assert_equal({ "set" => 1, "enabled" => 2 }, result.violations)
    assert_equal({ flag: nil }, result.counterexamples.fetch("enabled"))
  end

  def test_overridden_hash_iteration_cannot_change_the_counterexample
    input = { n: 5 }
    def input.each_pair = yield(:n, 0)
    result = SpecHike.exhaustive(input: [input]) { |input:| { Zero: input.fetch(:n).zero? } }
    assert_equal({ input: { n: 5 } }, result.counterexamples["Zero"])
  end

  def test_rejects_empty_runs_and_invalid_domains
    assert_raises(ArgumentError) { SpecHike.exhaustive(x: [0]) }
    assert_raises(ArgumentError) { SpecHike.exhaustive { flunk } }
    assert_raises(ArgumentError) { SpecHike.exhaustive("x" => [0]) { flunk } }
    assert_raises(SpecHike::Error) { SpecHike.exhaustive(x: []) { flunk } }
    assert_raises(SpecHike::Error) { SpecHike.exhaustive(x: [0], y: ->(x:) { 1..x }) { flunk } }
    cycle = []
    cycle << cycle
    [nil, "all", (0..), (..1), ("a".."z"), [Object.new], cycle].each do |domain|
      assert_raises(ArgumentError) { SpecHike.exhaustive(x: domain) { flunk } }
    end
  end

  def test_inconsistent_iteration_cannot_claim_complete_coverage
    code = <<~'CODE'
      Range.prepend(Module.new do
        def each(&block)
          return super unless self.begin == 10 && self.end == 12
          yield 10
          yield 11
          yield 12 if exclude_end?
        end
      end)
      [10..12, 10...12].each do |domain|
        seen = []
        begin
          SpecHike.exhaustive(n: domain) do |n:|
            seen << n
            { ok: true }
          end
          abort "accepted incorrect count"
        rescue SpecHike::Error
          abort unless seen == [10, 11]
        end
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike", "-e", code)
    assert status.success?, output
  end

  def test_limit_counts_prefixes_and_never_reports_a_partial_pass
    [0, -1, nil, 2.5].each do |limit|
      assert_raises(ArgumentError) { SpecHike.exhaustive(x: [0], limit: limit) { flunk } }
    end
    assert_raises(SpecHike::Error) { SpecHike.exhaustive(x: 1..10_001) { flunk } }
    infinite = Enumerator.new { |out| loop { out << 1 } }
    assert_raises(SpecHike::Error) { SpecHike.exhaustive(x: infinite, limit: 3) { flunk } }
    seen = []
    error = assert_raises(SpecHike::Error) do
      SpecHike.exhaustive(x: 1..2, y: 1..2, limit: 3) do |x:, y:|
        seen << [x, y]
        { ok: true }
      end
    end
    assert_includes error.message, "limit 3 exceeded at y"
    assert_equal [[1, 1], [1, 2]], seen
    assert_raises(SpecHike::Error) do
      SpecHike.exhaustive(x: [1, 2], y: [1, 2], z: ->(**) { [] }, limit: 3) { flunk }
    end
  end

  def test_rejects_vacuous_and_inconsistent_verdicts
    [nil, true, {}, { valid: 1 }, { valid: nil }, { "" => true }, { 2 => false },
     { valid: true, "valid" => false }].each do |verdict|
      assert_raises(ArgumentError) { SpecHike.exhaustive(x: [0]) { verdict } }
    end
    assert_raises(ArgumentError) do
      SpecHike.exhaustive(x: [0, 1]) { |x:| x.zero? ? { valid: true } : { other: true } }
    end
    result = SpecHike.exhaustive(x: 0..1) do |x:|
      x.zero? ? { a: true, b: true } : { "b" => true, "a" => true }
    end
    assert result.passed?
  end

  def test_retained_invariant_names_are_independent_of_mutable_keys
    name = +"First"
    checks = {}.compare_by_identity
    checks[name] = true
    error = assert_raises(ArgumentError) do
      SpecHike.exhaustive(x: 1..2) do |x:|
        name.replace("Second") if x == 2
        checks
      end
    end
    assert_includes error.message, "First"
  end

  def test_application_errors_propagate
    error = assert_raises(IOError) { SpecHike.exhaustive(x: [1]) { raise IOError, "unavailable" } }
    assert_equal "unavailable", error.message
  end
end
