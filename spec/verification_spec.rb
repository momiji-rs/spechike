# frozen_string_literal: true

require "spechike/rspec"

RSpec.describe "Stock allocation" do
  extend SpecHike::Examples

  subject(:allocate) { ->(quantity) { [quantity, capacity].min } }
  let(:capacity) { 3 }

  verify "explicit builders can call example helpers" do |plan|
    plan.domain :quantity, 0..(capacity + 1)
    plan.observe { |quantity:| allocate.call(quantity) }
    plan.invariant(:Capped) { |actual:, **| actual <= capacity }
  end

  verify "a purchase cannot exceed the available units" do
    domain :stock, 0..4
    domain :requested, 0..6
    observe { |stock:, requested:| [stock, requested].min }

    invariant(:WithinStock) { |stock:, actual:, **| actual <= stock }
    invariant :Fulfilled, when: ->(stock:, requested:, **) { requested <= stock } do |requested:, actual:, **|
      actual == requested
    end
  end
end
