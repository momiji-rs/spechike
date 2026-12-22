# frozen_string_literal: true

require "spechike/rspec"
require_relative "../examples/stock"

RSpec.describe "Ruby stock model" do
  it "replays a shortest counterexample without Java" do
    result = Stock.check(guard: false)
    expect(result).to violate_invariant(:Nonnegative)
    scenario = result.scenario(:stock)
    stock = 1
    orders = []
    observed = SpecHike.replay(scenario) do |replay|
      replay.action(:Buy) do |i:|
        orders << i
        stock -= 1
      end
      replay.observe(:stock) { stock }
    end
    expect(orders).to eq([1, 2])
    expect(observed).to match_trace(scenario.events)
    expect(stock).to eq(-1)
  end

  it "explores both guarded reservations" do
    result = Stock.check(guard: true)
    expect(result).to pass_verification
    expect(result.distinct_states).to eq(3)
  end
end
