# frozen_string_literal: true

require "spechike"

result = SpecHike.check(File.join(__dir__, "Stock.tla"), config: File.join(__dir__, "unsafe.cfg"))
abort "Expected an oversell" unless result.invariant == "Nonnegative"

orders = []
events = SpecHike.replay(result.trace(:stock, sets: [:orders])) do |replay|
  replay.action(:Buy) { |i:| orders << i }
  replay.observe(:stock) { 1 - orders.size }
  replay.observe(:orders, set: true) { orders }
end

puts JSON.pretty_generate(events)
