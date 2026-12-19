# frozen_string_literal: true

require "spechike"

result = SpecHike.check(File.join(__dir__, "Stock.tla"), config: File.join(__dir__, "unsafe.cfg"))
abort "Expected an oversell" unless result.invariant == "Nonnegative"

stock = 1
result.replay do |step|
  raise "Unexpected step" unless step.name == "Buy"
  raise "Precondition mismatch" unless step.before.fetch("stock") == stock

  stock -= 1
  raise "Replay diverged" unless step.after.fetch("stock") == stock

  puts "Buyer #{step.context.fetch('i')} placed an order. Stock is now #{stock}."
end
