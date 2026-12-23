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

  def test_replacements_before_or_after_construction_cannot_be_certified
    code = <<~'CODE'
      original = SpecHike::Lean.function(:n, body: "n - 1")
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
end
