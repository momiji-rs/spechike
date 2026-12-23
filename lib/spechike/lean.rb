# frozen_string_literal: true

require "spechike"
require "digest/sha2"
require_relative "lean/expression"
require_relative "lean/prover"
require_relative "lean/semantics"

module SpecHike
  class ProofFailure < VerificationFailure; end

  ProofResult = Data.define(:status, :source, :failure_message, :lean_version, :scope, :warnings) do
    def proved? = status == :proved
    alias passed? proved?

    def verify!
      raise ProofFailure, self unless proved?

      self
    end
  end

  class Report
    def prove(name, function, claim, **options)
      record(name, "lean") do
        raise ArgumentError, "Expected a Lean function" unless function.is_a?(Lean::Function)

        result = function.prove(claim, **options)
        [result, { status: result.status.to_s, complete: result.proved?, parameters: function.parameters.size,
                   guarded: !options[:given].nil?, lean_version: result.lean_version,
                   proof: result.scope, warnings: result.warnings, sha256: Digest::SHA256.hexdigest(result.source) }]
      end
    end
  end

  module Lean
    class Function
      attr_reader :parameters, :types, :expression

      def initialize(parameters, body, types)
        Semantics.check!
        unless parameters.any? && parameters.uniq == parameters && parameters.all? { |name| Semantics.identifier?(name) }
          raise ArgumentError, "Expected distinct parameter symbols other than result"
        end

        @parameters = parameters.dup.freeze
        unless types.is_a?(Hash) && (types.keys - parameters).empty? && types.values.all? { |t| Expression::TYPES.key?(t) }
          raise ArgumentError, "Invalid parameter types"
        end

        @types = parameters.to_h { |name| [name, types.fetch(name, Integer)] }.freeze
        @expression = Expression.new(@types).parse(body)
        freeze
      end

      def call(*inputs)
        Semantics.check!
        unless valid?(inputs)
          raise ArgumentError, "Expected #{parameters.size} typed arguments"
        end

        expression.evaluate.call(inputs)
      end

      def prove(claim, given: nil, witness: nil, lean: "lean", timeout: 10)
        Semantics.check!
        expression = Expression.new(types.merge(result: @expression.type))
        predicate = expression.parse(claim).expect(:boolean)
        raise ArgumentError, "The claim must reference result" unless expression.references.include?(:result)

        vars = parameters.each_index.map { |i| "x#{i}" }
        signature = vars.zip(types.values).map { |v, t| "(#{v} : #{Expression::TYPES.fetch(t)})" }.join(" ")
        goal = "(let x#{vars.size} := #{@expression.value}; #{predicate.source})"
        unless given.nil? && witness.nil?
          goal = guarded_goal(vars, goal, given, witness)
        end
        source = <<~LEAN
          import Std
          theorem specHike #{signature} : #{goal} := by
            (try dsimp only) <;> (try simp_all) <;> omega
          #print axioms specHike
          #eval IO.println ("SpecHike Lean " ++ Lean.versionString)
        LEAN
        scope = Ractor.make_shareable({ claim: claim, given: given, inputs: types.transform_values { |type| Expression::TYPES.fetch(type) },
                                       result: Expression::TYPES.fetch(@expression.type) }, copy: true)
        warnings = expression.warnings.freeze
        warnings.each { |message| warn "SpecHike: #{message}" }
        proof = Prover.new(lean, timeout).check(source.freeze, scope, warnings)
        Semantics.check!
        proof
      end

      private

      def valid?(values)
        values.is_a?(Array) && values.size == types.size && types.values.zip(values).all? do |type, value|
          type == Integer ? value.instance_of?(Integer) : value.equal?(true) || value.equal?(false)
        end
      end

      def guarded_goal(vars, goal, given, witness)
        unless given.is_a?(String) && valid?(witness)
          raise ArgumentError, "Provide a guard and one typed witness per parameter"
        end

        guard = Expression.new(types).parse(given).expect(:boolean)
        raise ArgumentError, "Witness does not satisfy the guard" unless guard.evaluate.call(witness)

        bindings = vars.zip(witness, types.values).map do |var, value, type|
          "let #{var} : #{Expression::TYPES.fetch(type)} := #{value}; "
        end.join
        "(#{bindings}#{guard.source}) ∧ (#{guard.source} → #{goal})"
      end
    end

    def self.function(*parameters, body:, types: {})
      Function.new(parameters, body, types)
    end
  end
end
