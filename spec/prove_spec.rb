# frozen_string_literal: true

require "spechike/rspec"
require "spechike/lean/expectation"

class ProofInventory
  def deficit = -1
  def available(stock) = stock > 0
  def remaining(stock, demand) = stock > demand ? stock - demand : 0
  def self.difference(a, b) = a - b
  def cap(claim, limit); [claim, limit].min; end
end

RSpec.describe ProofInventory do
  extend SpecHike::Examples

  if ENV["SPECHIKE_TEST_LEAN"] == "1"
    prove(:deficit) { expect(subject.deficit).to eq(-1) }
    prove :available, stock: Integer, given: "stock > 0", witness: [1] do |stock|
      expect(subject.available(stock)).to eq(true)
    end
    prove :available, stock: Integer, given: "stock <= 0", witness: [0] do |stock|
      expect(subject.available(stock)).to eq(false)
    end

    prove :cap, types: { claim: Integer, limit: Integer }, claim: "result <= limit", lean: "lean", timeout: 20

    prove :remaining, stock: Integer, demand: Integer do |stock, demand|
      expect(subject.remaining(stock, demand)).to be >= 0
    end

    prove :difference, on: :class, a: Integer, b: Integer do |a, b|
      expect(described_class.difference(a, b)).to eq(a - b)
    end

    prove :remaining, stock: Integer, demand: Integer, claim: "result == stock - demand",
                      given: "stock >= demand", witness: [0, 0]
  end

  def read(&block)
    SpecHike::Lean::Expectation.read(block, described_class.instance_method(:remaining), "subject")
  end

  it "rejects other dispatches, reordered parameters, side effects and unsupported matchers" do
    expect(read { |stock, demand| expect(subject.remaining(stock, demand)).to be >= 0 }).to eq("result >= 0")
    expect { read { |stock, demand| expect(subject.other(stock, demand)).to be >= 0 } }.to raise_error(ArgumentError)
    expect { read { |stock, demand| expect(subject.remaining(demand, stock)).to be >= 0 } }.to raise_error(ArgumentError)
    expect { read { |n| expect(subject.remaining(n, n)).to eq(0) } }.to raise_error(ArgumentError)
    expect { read { |stock, demand| expect(subject.remaining(stock, demand)).to be_zero } }.to raise_error(ArgumentError)
    expect { read { |stock, demand| raise; expect(subject.remaining(stock, demand)).to eq(0) } }.to raise_error(ArgumentError)
  end
end
