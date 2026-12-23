# frozen_string_literal: true

module SpecHike
  ExhaustiveResult = Data.define(:checked, :failed_cases, :violations, :counterexamples) do
    def passed? = failed_cases.zero?
    def violated? = !passed?
    def violated_invariants = violations.keys

    def verify!
      raise Violation, self if violated?

      self
    end

    def failure_message
      violation_message if violated?
    end

    def violation_message
      name, inputs = counterexamples.first
      "#{name} violated for #{Exhaustive.describe(inputs)} (#{failed_cases}/#{checked} cases failed)"
    end
  end

  class Exhaustive
    def self.describe(inputs)
      nodes = 100
      bytes = 512
      scan = proc do |value|
        nodes -= 1
        return "(large input)" if nodes.negative?

        case value
        when String then bytes -= value.bytesize
        when Symbol then bytes -= value.name.bytesize
        when Integer then bytes -= value.size
        when Array then value.each(&scan)
        when Hash
          value.each_pair do |key, item|
            scan.call(key)
            scan.call(item)
          end
        end
        return "(large input)" if bytes.negative?
      end
      scan.call(inputs)
      inputs.inspect
    end

    def initialize(domains, limit, &check)
      raise ArgumentError, "Provide a block returning named invariants" unless check
      raise ArgumentError, "Provide at least one input domain" if domains.empty?
      raise ArgumentError, "Expected a positive integer limit" unless limit.is_a?(Integer) && limit.positive?

      @limit = limit
      @check = check
      @domains = domains.map do |name, domain|
        raise ArgumentError, "Expected symbol input names" unless name.is_a?(Symbol)

        [name, domain.is_a?(Proc) ? domain : values(name, domain)]
      end
      @counts = Array.new(domains.size, 0)
      @failed_cases = 0
      @violations = Hash.new(0)
      @counterexamples = {}
    end

    def run
      visit({})
      raise Error, "No input combinations to check" if @counts.last.zero?

      ExhaustiveResult.new(@counts.last, @failed_cases, @violations.freeze, @counterexamples.freeze)
    end

    private

    def values(name, domain)
      case domain
      when Range
        unless domain.begin.is_a?(Integer) && domain.end.is_a?(Integer)
          raise ArgumentError, "Expected a finite integer range for #{name}"
        end
        check_limit(name, domain.size)
        domain
      when Array, Enumerator
        items = []
        domain.each_entry do |item|
          check_limit(name, items.length + 1)
          items << snapshot(item)
        end
        items
      else
        raise ArgumentError, "Expected an array, integer range or enumerator for #{name}"
      end
    end

    def snapshot(value, depth = 0, copies = [])
      raise ArgumentError, "Input nesting exceeds 100 levels" if depth > 100

      # Enumerator yields may reuse buffers. Share copies only within this yield and depth.
      cache = copies[depth] ||= {}.compare_by_identity
      return cache[value] if cache.key?(value)

      cache[value] = copy_value(value, depth + 1, copies)
    end

    def copy_value(value, depth, copies)
      case value
      when Hash
        unless value.instance_of?(Hash) && !value.default_proc && !value.compare_by_identity?
          raise ArgumentError, "Expected a plain hash without a default proc or identity comparison"
        end

        copy = Hash.new(snapshot(value.default, depth, copies))
        value.each_pair { |key, item| copy[snapshot(key, depth, copies)] = snapshot(item, depth, copies) }
        copy.freeze
      when Array then value.map { |v| snapshot(v, depth, copies) }.freeze
      when String then value.dup.freeze
      when Symbol, Integer, Float, TrueClass, FalseClass, NilClass then value
      else raise ArgumentError, "Unsupported input value #{value.class}"
      end
    end

    def check_limit(name, count)
      raise Error, "Input limit #{@limit} exceeded at #{name}" if count > @limit
    end

    def visit(inputs)
      depth = inputs.size
      name, domain = @domains.fetch(depth)
      domain = values(name, domain.call(**inputs)) if domain.is_a?(Proc)
      @counts[depth] += domain.size
      check_limit(name, @counts[depth])
      domain.each do |value|
        row = inputs.merge(name => value)
        depth + 1 == @domains.size ? evaluate(row) : visit(row)
      end
    end

    def evaluate(inputs)
      checks = @check.call(**inputs)
      unless checks.is_a?(Hash) && !checks.empty?
        raise ArgumentError, "Return a nonempty hash of named invariants for #{Exhaustive.describe(inputs)}"
      end

      validate_names(checks.keys, inputs)
      failed = false
      checks.each do |key, passed|
        next if passed.equal?(true)
        raise ArgumentError, "#{key} must return true or false for #{Exhaustive.describe(inputs)}" unless passed.equal?(false)

        failed = true
        @violations[key.to_s] += 1
        @counterexamples[key.to_s] ||= inputs.freeze
      end
      @failed_cases += 1 if failed
    end

    def validate_names(keys, inputs)
      names = keys.map do |key|
        unless (key.is_a?(String) || key.is_a?(Symbol)) && !key.to_s.strip.empty?
          raise ArgumentError, "Expected nonempty invariant names"
        end
        key.to_s
      end
      names.sort!
      @names ||= names.map { |name| name.dup.freeze }
      unless names.uniq == names && names == @names
        raise ArgumentError, "Expected the same distinct invariants #{@names.inspect} for #{Exhaustive.describe(inputs)}"
      end
    end
  end

  private_constant :Exhaustive

  def self.exhaustive(limit: 10_000, **domains, &check)
    Exhaustive.new(domains, limit, &check).run
  end
end
