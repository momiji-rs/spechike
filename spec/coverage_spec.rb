# frozen_string_literal: true

require "spechike/rspec"
require_relative "../examples/stock"

RSpec.describe "Stock guard coverage" do
  def check(buyers)
    goals = { AnotherBuyer: ->(stock:, orders:) { stock.zero? && (buyers - orders).any? } }
    Stock.check(guard: true, buyers: buyers, cover: goals)
  end

  it "reaches the guard with another buyer waiting" do
    result = check([1, 2])
    expect(result).to pass_verification
    expect(result).to cover_state(:AnotherBuyer)
    goal = result.coverage.fetch("AnotherBuyer")
    expect(goal.count).to eq(2)
    expect(goal.steps.map(&:name)).to eq(["Buy"])
  end

  it "reports when a bound prevents any second purchase attempt" do
    result = check([1])
    expect(result).not_to cover_state(:AnotherBuyer)
    expect(Stock.check(guard: false, buyers: [1])).to pass_verification
    expect { result.verify! }.to raise_error(SpecHike::MissingCoverage, /AnotherBuyer/)
  end
end
