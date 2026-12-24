# frozen_string_literal: true

module SpecHike
  PropertyResult = Data.define(:exhaustive, :proof, :model, :implementation) do
    def passed? = to_h.values.compact.all?(&:passed?)

    def failure_message
      to_h.filter_map { |kind, result| "#{kind}: #{result.failure_message}" if result && !result.passed? }.join("\n")
    end

    def verify!
      raise VerificationFailure, self unless passed?

      self
    end
  end

  module Lean
    class Contract
      attr_reader :claim, :given

      def initialize(function, claim, given)
        raise ArgumentError, "Expected a Lean function" unless function.is_a?(Function)

        @function = function
        @claim = claim.dup.freeze
        @given = given&.dup&.freeze
        @guard = Expression.new(function.types).parse(@given).expect(:boolean) unless @given.nil?
        parser = Expression.new(function.types.merge(result: function.expression.type))
        @predicate = parser.parse(@claim).expect(:boolean)
        raise ArgumentError, "The claim must reference result" unless parser.references.include?(:result)
      end

      def check(fields)
        inputs = arguments(fields)
        SpecHike.when(applicable?(inputs)) { holds?(inputs, @function.expression.evaluate.call(inputs)) }
      end

      def observe(projection)
        raise ArgumentError, "Project a hash with :result" unless Hash === projection

        fields = {}
        Hash.instance_method(:each_pair).bind_call(projection) do |key, value|
          raise ArgumentError, "Expected symbol projection keys" unless Symbol === key

          fields[key] = value
        end
        observed = fields.delete(:result) { raise ArgumentError, "Project a hash with :result" }
        inputs = arguments(fields)
        return false unless applicable?(inputs)

        expected = @function.expression.evaluate.call(inputs)
        expected.eql?(observed) && holds?(inputs, expected)
      end

      private

      def arguments(fields)
        names = @function.parameters
        raise ArgumentError, "Expected exactly #{names}" unless fields.size == names.size && (names - fields.keys).empty?

        @function.validate!(fields.values_at(*names))
      end

      def applicable?(inputs)
        @guard.nil? || @guard.evaluate.call(inputs)
      end

      def holds?(inputs, value)
        @predicate.evaluate.call(inputs + [value])
      end
    end
  end

  class Report
    def property(name, function, claim, domains:, given: nil, witness: nil, model: nil, implementation: nil,
                 lean: "lean", timeout: 10, limit: 10_000, max_steps: 100_000)
      record(name, "property") do
        raise ArgumentError, "Expected a model declaration" unless model.nil? || model.is_a?(Hash)
        raise ArgumentError, "Expected an implementation factory" unless implementation.nil? || implementation.respond_to?(:to_proc)
        raise ArgumentError, "Conformance requires a model" if implementation && !model
        raise ArgumentError, "A witness requires a proof" if lean.nil? && !witness.nil?

        contract = Lean::Contract.new(function, claim, given)
        function.check!
        label = String.new(name.to_s).freeze
        inputs = exhaustive_domains("#{label}/exhaustive", domains, limit, zero_arity: function.parameters.empty?) do |**row|
          { label => contract.check(row) }
        end
        unless lean.nil?
          proof = prove("#{label}/lean", function, contract.claim, given: contract.given, witness: witness,
                        lean: lean, timeout: timeout)
        end
        if model
          states = property_model(label, contract, **model)
          if implementation && states.passed?
            replay = conform("#{label}/implementation", states.graph, max_steps: max_steps, &implementation)
          end
        end
        function.check!
        result = PropertyResult.new(inputs, proof, states, replay)
        evidence = { exhaustive: inputs, lean: proof, model: states, implementation: replay }.to_h do |kind, value|
          key = "#{label}/#{kind}" if value
          status = if value
                     @checks.fetch(key).fetch(:status)
                   elsif kind == :implementation && implementation
                     "blocked"
                   else
                     "not_requested"
                   end
          [kind, { check: key, status: status }]
        end
        complete = evidence.values.all? do |cell|
          cell[:check] ? @checks.fetch(cell[:check]).fetch(:complete) : cell[:status] == "not_requested"
        end
        details = { status: result.passed? ? "passed" : "failed", complete: complete,
                    claim: contract.claim, given: contract.given, evidence: evidence }
        [result, details]
      end
    end

    private

    def property_model(label, contract, initial:, project:, transitions:, max_states: 10_000, max_transitions: 100_000)
      invariant = ->(**state) { contract.observe(project.call(**state)) }
      explore("#{label}/model", initial: initial, invariants: { label => invariant }, graph: true,
              max_states: max_states, max_transitions: max_transitions, &transitions)
    end
  end
end
