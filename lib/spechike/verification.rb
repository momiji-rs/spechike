# frozen_string_literal: true

module SpecHike
  class Verification
    def initialize
      @domains = {}
      @rules = {}
    end

    def domain(name, values = nil, &block)
      unless name.is_a?(Symbol) && !%i[limit actual].include?(name)
        raise ArgumentError, "Expected a domain symbol other than limit or actual"
      end
      raise ArgumentError, "Duplicate domain #{name}" if @domains.key?(name)
      raise ArgumentError, "Provide either a domain or a generator" if !values.nil? && block

      @domains[name] = block || values
    end

    def observe(&block)
      raise ArgumentError, "Expected one observation block" if @observe || !block

      @observe = block
    end

    def invariant(name, **options, &claim)
      unless (name.is_a?(Symbol) || name.is_a?(String)) && !name.to_s.strip.empty?
        raise ArgumentError, "Expected an invariant name"
      end
      key = String.new(name.to_s).freeze
      raise ArgumentError, "Duplicate invariant #{key}" if @rules.key?(key)
      raise ArgumentError, "Missing assertion for #{key}" unless claim
      unless options.empty? || (options.keys == [:when] && options[:when].respond_to?(:call))
        raise ArgumentError, "Expected an optional when: predicate"
      end

      @rules[key] = [options[:when], claim].freeze
    end

    def run(name, report, limit)
      raise ArgumentError, "Declare at least one invariant" if @rules.empty?

      @domains.freeze
      @rules.freeze
      freeze
      report.exhaustive(name, limit: limit, **@domains) do |**inputs|
        fields = @observe ? inputs.merge(actual: @observe.call(**inputs)) : inputs
        @rules.transform_values do |condition, claim|
          guard = condition ? condition.call(**fields) : true
          SpecHike.when(guard) { claim.call(**fields) }
        end
      end
    end
  end
  private_constant :Verification

  def self.verify(name, report: Report.new, limit: 10_000, &declaration)
    raise ArgumentError, "Provide a verification block" unless declaration

    plan = Verification.new
    declaration.arity.zero? ? plan.instance_exec(&declaration) : declaration.call(plan)
    plan.run(name, report, limit)
  end
end
