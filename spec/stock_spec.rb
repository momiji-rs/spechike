# frozen_string_literal: true

require "spechike/rspec"

RSpec.describe "Stock reservations" do
  let(:expected) { SpecHike::Trace.load(File.join(__dir__, "../examples/oversell.json")) }

  def check(config)
    dir = File.expand_path("../examples", __dir__)
    SpecHike.check("#{dir}/Stock.tla", config: "#{dir}/#{config}.cfg")
  end

  it "preserves stock with the guard" do
    expect(check("safe")).to pass_verification
  end

  it "oversells on the second order without the guard" do
    result = check("unsafe")
    expect(result).to violate_invariant("Nonnegative")
    expect(result.trace(:stock, &:name)).to match_trace(expected)
  end

  it "checks observed stock against the same fixture without running TLC" do
    stock = 1
    events = 2.times.map do
      stock -= 1
      SpecHike::Trace.event("Buy", stock: stock)
    end

    expect(events).to match_trace(expected)
  end
end
