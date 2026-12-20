# frozen_string_literal: true

require "spechike/rspec"

RSpec.describe "Finite input checks" do
  it "checks a capacity rule for every legal request" do
    result = SpecHike.exhaustive(stock: 0..5, request: ->(stock:) { 0..stock }) do |stock:, request:|
      { Nonnegative: stock - request >= 0 }
    end

    expect(result).to pass_verification
    expect(result.checked).to eq(21)
  end

  it "matches every violated property, including the second one" do
    result = SpecHike.exhaustive(stock: 0..1) do |stock:|
      { Positive: stock.positive?, Even: stock.even? }
    end

    expect(result).to violate_invariant("Positive")
    expect(result).to violate_invariant(:Even)
    expect { expect(result).to pass_verification }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /Positive violated for .*stock.*0.*2\/2/)
    expect { expect(result).to violate_invariant("Other") }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /got Positive, Even/)
  end
end
