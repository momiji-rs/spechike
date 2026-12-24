# frozen_string_literal: true

module SpecHike
  INAPPLICABLE = Object.new.freeze
  private_constant :INAPPLICABLE

  def self.when(condition)
    raise ArgumentError, "Expected a guarded assertion block" unless block_given?
    return INAPPLICABLE if false.equal?(condition)
    raise ArgumentError, "Guard must return true or false" unless true.equal?(condition)

    value = yield
    return value if true.equal?(value) || false.equal?(value)

    raise ArgumentError, "Guarded assertion must return true or false"
  end

  ExhaustiveResult = Data.define(:checked, :failed_cases, :violations, :counterexamples, :applicable) do
    def initialize(checked:, failed_cases:, violations:, counterexamples:, applicable: {}.freeze)
      super(checked: checked, failed_cases: failed_cases, violations: violations,
            counterexamples: counterexamples, applicable: applicable)
    end

    def passed? = !violated? && !uncovered?
    def violated? = failed_cases.positive?
    def uncovered? = !violated? && applicable.value?(0)
    def uncovered_invariants = applicable.select { |_, count| count.zero? }.keys

    def invariant_covered?(name)
      raise ArgumentError, "Expected an invariant name" unless name.is_a?(String) || name.is_a?(Symbol)

      applicable.fetch(name.to_s) { raise ArgumentError, "Unknown invariant #{name.inspect}" }.positive?
    end

    def violated_invariants = violations.keys

    def verify!
      raise Violation, self if violated?
      raise MissingCoverage, self if uncovered?

      self
    end

    def failure_message
      return violation_message if violated?
      return unless uncovered?

      "Uncovered invariants: #{uncovered_invariants.join(", ")} (#{checked} input combinations)"
    end

    def violation_message
      return unless violated?

      name, inputs = counterexamples.first
      "#{name} violated for #{Exhaustive.describe(inputs)} (#{failed_cases}/#{checked} cases failed)"
    end

    private

    def marshal_dump = deconstruct_keys(nil)

    def marshal_load(fields)
      initialize(**Ractor.make_shareable(fields, copy: true))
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

    def initialize(domains, limit, zero_arity: false, &check)
      raise ArgumentError, "Provide a block returning named invariants" unless check
      raise ArgumentError, "Provide at least one input domain" if domains.empty? && !zero_arity
      raise ArgumentError, "Expected a positive integer limit" unless limit.is_a?(Integer) && limit.positive?

      @limit = limit
      @check = check
      @domains = domains.map do |name, domain|
        raise ArgumentError, "Expected symbol input names" unless name.is_a?(Symbol)

        [name, Proc === domain ? domain : values(name, domain)]
      end
      @counts = Array.new(domains.size, 0)
      @applicable = Hash.new(0)
      @failed_cases = 0
      @violations = Hash.new(0)
      @counterexamples = {}
    end

    def run
      if @domains.empty?
        evaluate({})
        checked = 1
      else
        visit({})
        checked = @counts.last
      end
      raise Error, "No input combinations to check" if checked.zero?

      ExhaustiveResult.new(checked, @failed_cases, @violations.freeze, @counterexamples.freeze,
                           @applicable.freeze)
    end

    private

    def values(name, domain)
      case domain
      when Range
        unless Kernel.instance_method(:instance_of?).bind_call(domain, Range)
          raise ArgumentError, "Expected a plain range for #{name}"
        end

        first = Range.instance_method(:begin).bind_call(domain)
        last = Range.instance_method(:end).bind_call(domain)
        unless Integer === first && Integer === last
          raise ArgumentError, "Expected a finite integer range for #{name}"
        end

        range = Range.new(first, last, Range.instance_method(:exclude_end?).bind_call(domain))
        check_limit(name, range.size)
        range
      when Array, Enumerator
        items = []
        each = Array === domain ? Array.instance_method(:each).bind(domain) : domain.method(:each_entry)
        each.call do |item|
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
        Hash.instance_method(:each_pair).bind_call(value) do |key, item|
          copy[snapshot(key, depth, copies)] = snapshot(item, depth, copies)
        end
        copy.freeze
      when Array then Array.instance_method(:map).bind_call(value) { |v| snapshot(v, depth, copies) }.freeze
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
      domain = values(name, domain.call(**inputs)) if Proc === domain
      expected = @counts[depth] + domain.size
      check_limit(name, expected)
      domain.each do |value|
        @counts[depth] += 1
        raise Error, "Too many values yielded for #{name}" if @counts[depth] > expected

        row = inputs.merge(name => value)
        depth + 1 == @domains.size ? evaluate(row) : visit(row)
      end
      raise Error, "Too few values yielded for #{name}" if @counts[depth] < expected
    end

    def evaluate(inputs)
      checks = @check.call(**inputs)
      unless checks.is_a?(Hash) && !checks.empty?
        raise ArgumentError, "Return a nonempty hash of named invariants for #{Exhaustive.describe(inputs)}"
      end

      validate_names(checks.keys, inputs)
      failed = false
      checks.each do |key, passed|
        name = String.new(key.to_s).freeze
        skipped = INAPPLICABLE.equal?(passed)
        @applicable[name] += skipped ? 0 : 1
        next if skipped || true.equal?(passed)
        raise ArgumentError, "#{key} must return true or false for #{Exhaustive.describe(inputs)}" unless false.equal?(passed)

        failed = true
        @violations[name] += 1
        @counterexamples[name] ||= inputs.freeze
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
      @names ||= names.map { |name| String.new(name).freeze }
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
