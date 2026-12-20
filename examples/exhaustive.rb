# frozen_string_literal: true

require "spechike"

module Refund
  module_function

  def split(balances, request, bounded:)
    total = balances.sum
    capacity = total
    left = request
    balances.map.with_index do |room, index|
      capacity -= room
      nearest = Rational(request * room, total).round
      share = if bounded
                nearest.clamp([0, left - capacity].max, [room, left].min)
              elsif room.zero?
                0
              elsif index == balances.size - 1
                left
              else
                nearest
              end
      left -= share
      share
    end
  end

  def check(bounded:)
    SpecHike.exhaustive(
      balances: [0, 1, 2].repeated_permutation(5),
      request: ->(balances:) { 1..balances.sum }
    ) do |balances:, request:|
      shares = split(balances, request, bounded: bounded)
      {
        Nonnegative: shares.all? { |share| share >= 0 },
        WithinBalance: shares.zip(balances).all? { |share, room| share <= room },
        NoShortfall: shares.sum >= request,
        NoExcess: shares.sum <= request
      }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  original = Refund.check(bounded: false)
  puts "Original failed #{original.failed_cases} of #{original.checked} cases"
  original.counterexamples.each do |name, inputs|
    puts "#{name} failed #{original.violations.fetch(name)} times. First input #{inputs.inspect}"
  end

  bounded = Refund.check(bounded: true).verify!
  puts "Bounded passed all #{bounded.checked} cases"
end
