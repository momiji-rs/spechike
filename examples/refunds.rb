# frozen_string_literal: true

require "spechike/lean"

class RefundBalance
  def self.remaining(paid, refunded)
    paid - refunded
  end

  def initialize(paid)
    @paid = paid
    @refunded = 0
  end

  def snapshot
    { paid: @paid, refunded: @refunded, result: self.class.remaining(@paid, @refunded) }
  end

  def enabled_actions
    @refunded < @paid ? [[:Refund, {}]] : []
  end

  def apply(_name, _context)
    @refunded += 1
  end
end

if $PROGRAM_NAME == __FILE__
  balance = SpecHike::Lean.from_method(RefundBalance.method(:remaining), paid: Integer, refunded: Integer)
  report = SpecHike::Report.new(bounds: { paid: 5, refunded: 5 }, assumptions: ["Integer cents", "Sequential refunds"])
  model = {
    initial: { paid: 5, refunded: 0, result: 5 },
    project: ->(**state) { state },
    transitions: lambda do |step, paid:, refunded:, result:|
      step.call(:Refund, { paid: paid, refunded: refunded + 1, result: result - 1 }) if result.positive?
    end
  }
  begin
    { Conservation: "result + refunded == paid", Nonnegative: "result >= 0",
      NeverExceedsBalance: "result <= paid" }.each do |name, claim|
      row = report.property(name, balance, claim, domains: { paid: 0..5, refunded: 0..5 },
                            given: "paid >= refunded && refunded >= 0", witness: [1, 1], model: model,
                            implementation: ->(root) { RefundBalance.new(root.fetch("paid")) })
      File.write(File.join(ARGV.fetch(0), "Refund#{name}.lean"), row.proof.source)
    end
    report.verify!
  ensure
    report.write(File.join(ARGV.fetch(0), "refunds.json"))
  end
end
