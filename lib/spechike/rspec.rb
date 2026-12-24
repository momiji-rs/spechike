# frozen_string_literal: true

require "spechike"
require "rspec/expectations"

module SpecHike
  module TraceDiff
    module_function

    def first(expected, actual)
      raise ArgumentError, "Expected two trace arrays" unless expected.is_a?(Array) && actual.is_a?(Array)

      [expected.size, actual.size].max.times do |index|
        position = "step #{index + 1}"
        return "#{position} unexpected #{actual[index].inspect}" if index >= expected.size
        return "#{position} missing #{expected[index].inspect}" if index >= actual.size

        left, right = expected[index], actual[index]
        next if left == right

        if left.is_a?(Hash) && right.is_a?(Hash)
          key = (left.keys | right.keys).find { |k| left.key?(k) != right.key?(k) || left[k] != right[k] }
          action = left["action"] || left[:action]
          position = [position, action, key].compact.join(" ")
          left = left.fetch(key, :missing)
          right = right.fetch(key, :missing)
        end
        return "#{position} expected #{left.inspect}, got #{right.inspect}"
      end
      nil
    end
  end
end

RSpec::Matchers.define :pass_verification do
  match { |result| result.passed? }
  failure_message { |result| result.failure_message }
end

RSpec::Matchers.define :cover_invariant do |name|
  match { |result| result.invariant_covered?(name) }
  failure_message { |result| "expected #{name} to apply to at least one of #{result.checked} input combinations" }

  failure_message_when_negated do |result|
    "expected #{name} to be inapplicable, applied to #{result.applicable.fetch(name.to_s)} input combinations"
  end
end

RSpec::Matchers.define :cover_transition do |name|
  match { |result| result.transition_covered?(name) }
  failure_message { "expected a reachable transition matching #{name}" }
  failure_message_when_negated do |result|
    path = result.transition_coverage.fetch(name.to_s).steps.map(&:name).join(" -> ")
    "unexpected transition #{name} (#{path})"
  end
end

RSpec::Matchers.define :cover_state do |name|
  match { |result| result.covered?(name) }
  failure_message { |result| "expected #{name} to be reached in #{result.distinct_states} distinct states" }

  failure_message_when_negated do |result|
    steps = result.coverage.fetch(name.to_s).steps
    path = steps.empty? ? "initial state" : steps.map(&:name).join(" -> ")
    "unexpectedly reached #{name} (#{path})"
  end
end

RSpec::Matchers.define :violate_invariant do |name|
  match { |result| result.violated? && result.violated_invariants.include?(name.to_s) }

  failure_message do |result|
    if result.violated?
      "expected violation of #{name}, got #{result.violated_invariants.join(", ")}"
    elsif result.passed?
      "expected #{name} to be violated, but verification passed"
    else
      "expected #{name} to be violated, got #{result.failure_message}"
    end
  end
end

RSpec::Matchers.define :match_trace do |expected|
  match do |events|
    @difference = SpecHike::TraceDiff.first(expected, events)
    @difference.nil?
  end
  failure_message { @difference }
end

RSpec::Matchers.define :match_state_graph do |expected|
  match do |actual|
    unless expected.is_a?(SpecHike::StateGraph) && actual.is_a?(SpecHike::StateGraph)
      raise ArgumentError, "Expected two SpecHike state graphs"
    end

    expected == actual
  end

  failure_message do |actual|
    differences = []
    [:initial_states, :states, :transitions].each do |field|
      left = expected.public_send(field)
      right = actual.public_send(field)
      missing = left - right
      unexpected = right - left
      if field == :transitions && (change = changed_target(missing, unexpected))
        differences << change
      else
        differences << describe_difference("missing", field, missing) unless missing.empty?
        differences << describe_difference("unexpected", field, unexpected) unless unexpected.empty?
      end
    end
    differences.join("\n")
  end

  def changed_target(missing, unexpected)
    targets = unexpected.to_h { |edge| [[edge.before, edge.name, edge.context], edge.after] }
    missing.each do |edge|
      target = targets[[edge.before, edge.name, edge.context]]
      next unless target

      return "missing transitions (#{missing.size}), unexpected transitions (#{unexpected.size})\n" \
             "#{edge.name}#{edge.context.inspect} from #{edge.before.inspect}\n" \
             "expected target #{edge.after.inspect}, got #{target.inspect}"
    end
    nil
  end

  def describe_difference(kind, field, entries)
    example = entries.first
    if field == :transitions
      example = "#{example.before.inspect} --#{example.name}#{example.context.inspect}--> #{example.after.inspect}"
    end
    "#{kind} #{field.to_s.tr('_', ' ')} (#{entries.size}), first #{example}"
  end
end

module SpecHike
  module Examples
    def prove(name, claim: nil, on: :instance, given: nil, witness: nil, types: {}, **options, &block)
      require "spechike/lean/expectation"
      raise ArgumentError, "Provide one claim or proof block" unless claim.nil? != block.nil?
      raise ArgumentError, "Unknown method scope" unless %i[instance class].include?(on)

      prover = options.slice(:lean, :timeout)
      shorthand = options.except(:lean, :timeout)
      raise ArgumentError, "Expected a hash of parameter types" unless types.is_a?(Hash)
      raise ArgumentError, "Duplicate parameter types" if types.keys.intersect?(shorthand.keys)

      parameters = types.merge(shorthand)
      it("proves #{name}") do
        target = on == :class ? Lean::Lookup.bound(described_class, name) : Lean::Lookup.public_instance(described_class, name)
        function = if on == :class
                     Lean.from_method(target, **parameters)
                   else
                     Lean.from_method(described_class, name, **parameters)
                   end
        receiver = on == :class ? "described_class" : "subject"
        predicate = claim || Lean::Expectation.read(block, target, receiver)
        function.prove(predicate, given: given, witness: witness, **prover).verify!
      end
    end

    def verify(name, **options, &declaration)
      it(name.to_s) do
        result = if declaration && !declaration.arity.zero?
                   SpecHike.verify(name, **options) { |plan| instance_exec(plan, &declaration) }
                 else
                   SpecHike.verify(name, **options, &declaration)
                 end
        expect(result).to pass_verification
      end
    end
  end
end
