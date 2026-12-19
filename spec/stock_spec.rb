# frozen_string_literal: true

require "spechike/rspec"

RSpec.describe "Stock reservations" do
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

    events = result.steps.map do |step|
      { action: step.name, stock: step.after.fetch("stock") }
    end
    expect(events).to match_trace([
      { action: "Buy", stock: 0 },
      { action: "Buy", stock: -1 }
    ])
  end
end
