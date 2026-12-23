# frozen_string_literal: true

require "spechike/rspec"

RSpec.describe "Stock guard coverage" do
  def check(buyers)
    SpecHike.explore(
      initial: { stock: 1, orders: [] },
      invariants: { Nonnegative: ->(stock:, **) { stock >= 0 } },
      cover: { AnotherBuyer: ->(stock:, orders:) { stock.zero? && (buyers - orders).any? } }
    ) do |step, stock:, orders:|
      next if stock.zero?

      (buyers - orders).each do |id|
        step.call(:Buy, { stock: stock - 1, orders: (orders + [id]).sort }, i: id)
      end
    end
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
    expect { result.verify! }.to raise_error(SpecHike::MissingCoverage, /AnotherBuyer/)
  end
end
