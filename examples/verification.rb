# frozen_string_literal: true

require "spechike"

class Shop
  def snapshot
    { stock: @buyer ? 0 : 1, orders: Array(@buyer) }
  end

  def enabled_actions
    return [[:Idle, {}]] if @buyer

    [[:Buy, { i: 1 }], [:Buy, { i: 2 }], [:Idle, {}]]
  end

  def apply(name, context)
    @buyer = context.fetch("i") if name == "Buy"
  end
end

report = SpecHike::Report.new(bounds: { buyers: 2, stock: 1 }, assumptions: ["Sequential purchases"])
begin
  report.exhaustive("capacity", stock: 0..1, demand: 0..2) do |stock:, demand:|
    sold = [stock, demand].min
    { Nonnegative: stock - sold >= 0, SellOut: SpecHike.when(demand > stock) { sold == stock } }
  end
  ruby = report.explore(
    "stock", initial: { stock: 1, orders: [] }, graph: true,
    invariants: { Nonnegative: ->(stock:, **) { stock >= 0 } },
    cover: { SoldOut: ->(stock:, **) { stock.zero? } },
    cover_transitions: { IdleAfterSale: ->(e) { e.name == "Idle" && e.before["stock"].zero? } }
  ) do |step, stock:, orders:|
    step.call(:Idle, { stock: stock, orders: orders })
    next if stock.zero?

    ([1, 2] - orders).each { |id| step.call(:Buy, { stock: stock - 1, orders: orders + [id] }, i: id) }
  end
  tlc = report.check("tla", File.join(__dir__, "Stock.tla"), config: File.join(__dir__, "safe.cfg"), graph: true)
  report.compare("agreement", ruby.graph, tlc.graph)
  report.conform("shop", tlc.graph) { Shop.new }
  report.verify!
ensure
  report.write(ARGV.fetch(0))
end
