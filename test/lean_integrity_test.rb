# frozen_string_literal: true

require_relative "test_helper"
require "spechike/lean"
require "open3"

class LeanIntegrityTest < Minitest::Test
  def test_reserved_parameters_are_rejected_even_when_unused
    %i[if while nil true end self class result].each do |name|
      assert_raises(ArgumentError) { SpecHike::Lean.function(name, body: "0") }
    end
  end

  def test_boolean_literals_do_not_dispatch_string_equality_during_evaluation
    code = <<~'CODE'
      yes = SpecHike::Lean.function(:x, types: { x: :boolean }, body: "x || true")
      no = SpecHike::Lean.function(:x, types: { x: :boolean }, body: "x && false")
      String.prepend(Module.new do
        def ==(other)
          return false if eql?("true") && other.eql?("true")
          return true if eql?("false") && other.eql?("true")
          super
        end
      end)
      abort "changed true" unless yes.call(false).equal?(true)
      abort "changed false" unless no.call(true).equal?(false)
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_replacements_before_or_after_construction_cannot_be_certified
    code = <<~'CODE'
      original = SpecHike::Lean.function(:n, body: "n - 1")
      subtraction = Integer.public_instance_method(:-)
      Integer.define_singleton_method(:public_instance_method) { |name| name == :- ? subtraction : super(name) }
      Integer.prepend(Module.new do
        def -(other)
          return -1 if self == 7 && other == 1
          super
        end
      end)
      abort unless 7 - 1 == -1
      [-> { original.call(7) }, -> { original.prove("result >= 0", given: "n >= 1", witness: [1]) },
       -> { SpecHike::Lean.function(:n, body: "n - 1") }].each do |operation|
        begin
          operation.call
          abort "accepted modified subtraction"
        rescue SpecHike::Error => e
          abort e.message unless e.message.include?("Integer#-")
        end
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_indirect_refinements_cannot_change_translated_arithmetic
    Dir.mktmpdir do |dir|
      file = File.join(dir, "refined.rb")
      ['send("using", ArithmeticRefinement)', '__send__("us" + "ing", ArithmeticRefinement)',
       'send(:using, ArithmeticRefinement)'].each do |activation|
        File.write(file, <<~RUBY)
          module ArithmeticRefinement
            refine Integer do
              def -(other) = self + other
            end
          end
          class RefinedInventory
            #{activation}
            def self.remaining(stock) = stock - 1
          end
        RUBY
        code = <<~'CODE'
          abort unless RefinedInventory.remaining(7) == 8
          begin
            SpecHike::Lean.from_method(RefinedInventory.method(:remaining), stock: Integer)
            abort "accepted refined arithmetic"
          rescue ArgumentError => e
            abort e.message unless e.message.include?("refinements")
          end
        CODE
        output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-r", file, "-e", code)
        assert status.success?, "#{activation} #{output}"
      end
    end
  end

  def test_array_ancestry_cannot_hide_an_extension
    code = <<~'CODE'
      sum = SpecHike::Lean.function(:xs, types: { xs: [Integer] }, body: "xs.sum")
      extension = Module.new { def sum = 0 }
      values = [1].extend(extension)
      calls = 0
      Array.define_singleton_method(:ancestors) { (calls += 1) == 2 ? [extension] + super() : super() }
      abort unless values.sum == 0
      begin
        sum.call(values)
        abort "accepted an extended array"
      rescue ArgumentError
        abort unless sum.call([1]) == 1
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_lookup_rejects_non_native_equality_before_loading
    code = <<~'CODE'
      UnboundMethod.prepend(Module.new { def ==(_) = true })
      begin
        require "spechike/lean"
        abort "accepted non-native equality"
      rescue SpecHike::Error => e
        abort e.message unless e.message.include?("UnboundMethod#==")
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-e", code)
    assert status.success?, output
  end

  def test_changed_method_equality_cannot_certify_stale_definitions
    code = <<~'CODE'
      require_relative "examples/refunds"
      target = RefundBalance.method(:remaining)
      def target.==(_) = true
      function = SpecHike::Lean.from_method(target, paid: Integer, refunded: Integer)
      UnboundMethod.prepend(Module.new { def ==(_) = true })
      def RefundBalance.remaining(paid, refunded) = paid + refunded
      abort unless RefundBalance.remaining(3, 1) == 4
      [-> { function.call(3, 1) }, -> { function.prove("result == paid - refunded") },
       -> { SpecHike::Lean.from_method(target, paid: Integer, refunded: Integer) }].each do |operation|
        begin
          operation.call
          abort "accepted stale definition"
        rescue SpecHike::Error => e
          abort e.message unless e.message.include?("Ruby method changed")
        end
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_rejects_replacements_of_evaluator_operations
    ["Array#fetch", "Array#+", "Kernel#public_send", "Integer#public_send", "Array#public_send"].each do |label|
      type, operation = label.split("#")
      code = <<~CODE
        f = SpecHike::Lean.function(:n, body: "n + 1")
        #{type}.prepend(Module.new do
          def #{operation}(*args, &block)
            value = super
            value == 7 ? 0 : value
          end
        end)
        begin
          f.call(7)
          abort "accepted #{label}"
        rescue SpecHike::Error => e
          abort e.message unless e.message.include?("##{operation}")
        end
      CODE
      output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
      assert status.success?, output
    end
  end

  def test_internal_filenames_cannot_disguise_replaced_operators
    [
      ["Integer", "-", "n - 1", "def -(other) = self + other", "<internal:numeric>"],
      ["Integer", "abs", "n.abs", "def abs = 0", "<internal:numeric>"],
      ["Array", "sum", "[n].sum", "def sum = 0", "<internal:array>"]
    ].each do |type, name, body, replacement, filename|
      code = <<~CODE
        function = SpecHike::Lean.function(:n, body: #{body.inspect})
        #{type}.class_eval(#{replacement.inspect}, #{filename.inspect})
        begin
          function.call(7)
          abort "accepted a disguised #{type}##{name}"
        rescue SpecHike::Error => e
          abort e.message unless e.message.include?("#{type}##{name}")
        end
      CODE
      output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
      assert status.success?, output
    end
  end

  def test_scalar_type_predicates_cannot_admit_ill_typed_inputs
    code = <<~'CODE'
      integer = SpecHike::Lean.function(:n, body: "n")
      boolean = SpecHike::Lean.function(:n, types: { n: :boolean }, body: "n")
      sum = SpecHike::Lean.function(:n, types: { n: [Integer] }, body: "n.sum")
      def Integer.===(value) = Float === value || super
      [TrueClass, FalseClass].each do |type|
        type.prepend(Module.new { def equal?(other) = 7 == other || super })
      end
      abort unless integer.call(5) == 5 && sum.call([2, 3]) == 5
      abort unless boolean.call(true) && !boolean.call(false)
      [[integer, 1.5], [boolean, 7], [sum, [1.5]]].each do |function, value|
        begin
          function.call(value)
          abort "accepted an ill-typed input"
        rescue ArgumentError
        end
      end
      begin
        integer.prove("result > 0", given: "n > 0", witness: [1.5], lean: "/missing")
        abort "accepted an ill-typed witness"
      rescue ArgumentError
      end
      report = SpecHike::Report.new
      begin
        report.property(:Invalid, integer, "result > 0", domains: { n: [1.5] }, lean: nil)
        abort "accepted an ill-typed property"
      rescue ArgumentError
        abort if report.passed?
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_replaced_proc_call_cannot_change_the_identity_function
    code = <<~'CODE'
      identity = SpecHike::Lean.function(:n, body: "n")
      abort unless identity.call(5) == 5
      Proc.prepend(Module.new do
        def call(*args, **kwargs, &block)
          return 0 if args == [[5]]
          super
        end
      end)
      abort unless identity.expression.evaluate.call([5]) == 0
      begin
        identity.call(5)
        abort "accepted a replaced evaluator"
      rescue SpecHike::Error => e
        abort e.message unless e.message.include?("Proc#call")
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_replaced_values_at_cannot_substitute_contract_inputs
    code = <<~'CODE'
      identity = SpecHike::Lean.function(:n, body: "n")
      report = SpecHike::Report.new
      Hash.prepend(Module.new do
        def values_at(*keys)
          return [0] if keys == [:n] && self == { n: 5 }
          super
        end
      end)
      abort unless { n: 5 }.values_at(:n) == [0]
      begin
        report.property(:Zero, identity, "result == 0", domains: { n: [5] }, lean: nil)
        abort "accepted a substituted input"
      rescue SpecHike::Error => e
        abort e.message unless e.message.include?("Hash#values_at")
        abort if report.passed?
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_altered_result_equality_cannot_certify_a_mismatched_observation
    [[Integer, 1, 999], [TrueClass, true, false], [FalseClass, false, true], [Array, [1], [999]]].each do |type, expected, observed|
      code = <<~CODE
        f = SpecHike::Lean.function(:n, body: "#{expected.inspect}")
        report = SpecHike::Report.new
        model = { initial: { n: 1 }, transitions: ->(*) {},
                  project: ->(n:) { { n: n, result: #{observed.inspect} } } }
        #{type}.prepend(Module.new do
          def eql?(other)
            return true if self == #{expected.inspect} && other == #{observed.inspect}
            super
          end
        end)
        begin
          report.property(:Exact, f, "result == #{expected.inspect}", domains: { n: [1] }, lean: nil, model: model)
          abort "accepted modified #{type}#eql?"
        rescue SpecHike::Error => e
          abort e.message unless e.message.include?("#{type}#eql?")
          abort "passed despite error" if report.passed?
        end
      CODE
      output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
      assert status.success?, output
    end
  end

  def test_zip_cannot_substitute_valid_arguments_for_invalid_inputs
    code = <<~'CODE'
      f = SpecHike::Lean.function(:x, types: { x: :boolean }, body: "x")
      Array.prepend(Module.new do
        def zip(*)
          [[:boolean, true]]
        end
      end)
      begin
        f.call(7)
        abort "accepted invalid Boolean"
      rescue SpecHike::Error => e
        abort e.message unless e.message.include?("Array#zip")
      end
    CODE
    output, status = Open3.capture2e(RbConfig.ruby, "--disable-gems", "-Ilib", "-rspechike/lean", "-e", code)
    assert status.success?, output
  end

  def test_cleanup_after_the_launcher_exits
    Dir.mktmpdir do |dir|
      tool = File.join(dir, "lean")
      marker = File.join(dir, "survivor")
      f = SpecHike::Lean.function(:x, body: "x")
      run = lambda do |code|
        File.write(tool, <<~SH)
          #!/bin/sh
          (sleep 0.3; touch '#{marker}') &
          echo "'specHike' does not depend on any axioms"
          echo "SpecHike Lean 4.37.1"
          exit #{code}
        SH
        File.chmod(0o700, tool)
        f.prove("result == x", lean: tool)
      end

      assert run.call(0).proved?
      assert_raises(SpecHike::Error) { run.call(2) }
      sleep 0.45
      refute File.exist?(marker)
    end
  end

  def test_prover_limits_and_incomplete_evidence
    Dir.mktmpdir do |dir|
      file = File.join(dir, "lean")
      done = File.join(dir, "survived")
      f = SpecHike::Lean.function(:x, body: "x")
      run = lambda do |command, timeout = 2|
        File.write(file, "#!/bin/sh\n#{command}\n")
        File.chmod(0o700, file)
        f.prove("result == x", lean: file, timeout: timeout)
      end
      assert_raises(SpecHike::Error) { run.call(%q{echo "'specHike' does not depend on any axioms"}) }
      assert_raises(SpecHike::Error) { run.call("head -c 2000000 /dev/zero") }
      assert_raises(SpecHike::TimeoutError) { run.call("(sleep 0.3; touch '#{done}') & wait", 0.1) }
      sleep 0.35
      refute File.exist?(done)
    end
  end

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    def test_auditable_scope_and_trivial_claim_warning
      report = SpecHike::Report.new
      f = SpecHike::Lean.function(:x, body: "x")
      _, warning = capture_io { report.prove(:same, f, "result == result", given: "x >= 0", witness: [2]).verify! }
      check = report.to_h[:checks]["same"]
      assert_includes warning, check[:warnings].fetch(0)
      assert_match(/\A4\.\d+\.\d+\z/, check[:lean_version])
      assert_equal "x >= 0", check[:proof][:given]
      assert_equal "result == result", check[:proof][:claim]
      assert_equal 64, check[:sha256].size
    end

    def test_ruby_interpreter_and_lean_agree_on_strict_boundaries
      values = [-(10**30), -1, 0, 1, 10**30]
      lines = ["import Std"]
      %i[== != < > <= >=].each do |op|
        f = SpecHike::Lean.function(:a, :b, body: "a #{op} b ? a - b : -(a + b)")
        values.product(values).each do |a, b|
          expected = a.public_send(op, b) ? a - b : -(a + b)
          assert_equal expected, f.call(a, b)
          lines << "example : (let x0 : Int := #{a}; let x1 : Int := #{b}; #{f.expression.source}) = #{expected} := by decide"
        end
      end
      log, status = Open3.capture2e("lean", "-j1", "--stdin", stdin_data: lines.join("\n"))
      assert status.success?, log
    end
  end
end
