# frozen_string_literal: true

require_relative "test_helper"
require_relative "../examples/exhaustive"

class RefundTest < Minitest::Test
  def test_original_rounding_failures
    result = Refund.check(bounded: false)
    assert_equal 1215, result.checked
    assert_equal 186, result.failed_cases
    assert_equal({ "Nonnegative" => 29, "WithinBalance" => 8, "NoShortfall" => 49, "NoExcess" => 100 },
                 result.violations)
    assert_equal({ balances: [0, 0, 1, 1, 0], request: 1 }, result.counterexamples.fetch("NoExcess"))
  end

  def test_bounded_rounding
    result = Refund.check(bounded: true)
    assert_equal 1215, result.checked
    assert_equal 0, result.failed_cases
    assert result.passed?
  end
end
