# frozen_string_literal: true

require "spechike"

module Stock
  def self.check(guard:, graph: false, buyers: [1, 2], cover: nil)
    SpecHike.explore(
      graph: graph,
      cover: cover,
      initial: { stock: 1, orders: [] },
      invariants: { Nonnegative: ->(stock:, **) { stock >= 0 } }
    ) do |step, stock:, orders:|
      step.call(:Idle, { stock: stock, orders: orders })
      next if guard && stock.zero?

      (buyers - orders).each do |id|
        step.call(:Buy, { stock: stock - 1, orders: (orders + [id]).sort }, i: id)
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  puts Stock.check(guard: false).violation_message
  puts "Guarded: #{Stock.check(guard: true).verify!.distinct_states} states"
end
