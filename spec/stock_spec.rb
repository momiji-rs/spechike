# frozen_string_literal: true

require "spechike/rspec"
require_relative "../examples/stock"

RSpec.describe "Stock reservations" do
  let(:expected) { SpecHike::Trace.load(File.join(__dir__, "../examples/oversell.json")) }

  def check(config)
    dir = File.expand_path("../examples", __dir__)
    SpecHike.check("#{dir}/Stock.tla", config: "#{dir}/#{config}.cfg")
  end

  it "preserves stock with the guard" do
    result = check("safe")
    expect(result).to pass_verification
    expect(Stock.check(guard: true).verify!.distinct_states).to eq(result.distinct_states)
  end

  it "oversells on the second order without the guard" do
    result = check("unsafe")
    expect(result).to violate_invariant("Nonnegative")
    expect(result.trace(:stock, &:name)).to match_trace(expected)
    scenario = SpecHike::Scenario.load(File.join(__dir__, "../examples/oversell-scenario.json"))
    expect(result.scenario(:stock, &:name)).to eq(scenario)
    expect(Stock.check(guard: false).scenario(:stock, &:name)).to eq(scenario)
  end

  it "checks observed stock against the same fixture without running TLC" do
    stock = 1
    events = 2.times.map do
      stock -= 1
      SpecHike::Trace.event("Buy", stock: stock)
    end

    expect(events).to match_trace(expected)
  end

  it "drives a Ruby operation from the fixture" do
    stock = 1
    events = SpecHike.replay(expected) do |replay|
      replay.action(:Buy) { stock -= 1 }
      replay.observe(:stock) { stock }
    end

    expect(events).to match_trace(expected)
    expect(stock).to eq(-1)
  end

  it "reports the step where a guarded implementation diverges" do
    stock = 1
    expect do
      SpecHike.replay(expected) do |replay|
        replay.action(:Buy) { stock -= 1 if stock.positive? }
        replay.observe(:stock) { stock }
      end
    end.to raise_error(SpecHike::StateMismatch, "step 2 Buy stock expected -1, got 0")
  end
end
