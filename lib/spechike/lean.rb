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
        raise ArgumentError, "Expected an integer function" unless function.is_a?(Lean::Function)

        result = function.prove(claim, **options)
        [result, { status: result.status.to_s, complete: result.proved?, parameters: function.parameters.size,
                   guarded: !options[:given].nil?, lean_version: result.lean_version,
                   proof: result.scope, warnings: result.warnings, sha256: Digest::SHA256.hexdigest(result.source) }]
      end
    end
  end

  module Lean
    class Function
      attr_reader :parameters, :expression

      def initialize(parameters, body)
        Semantics.check!
        unless parameters.any? && parameters.uniq == parameters && parameters.all? { |name| Semantics.identifier?(name) }
          raise ArgumentError, "Expected distinct parameter symbols other than result"
        end

        @parameters = parameters.dup.freeze
        @expression = Expression.new(@parameters, body).integer
        freeze
      end

      def call(*inputs)
        Semantics.check!
        unless inputs.size == parameters.size && inputs.all?(Integer)
          raise ArgumentError, "Expected #{parameters.size} integer arguments"
        end

        expression.evaluate.call(inputs)
      end

      def prove(claim, given: nil, witness: nil, lean: "lean", timeout: 10)
        Semantics.check!
        expression = Expression.new(parameters + [:result], claim)
        predicate = expression.predicate
        raise ArgumentError, "The claim must reference result" unless expression.references.include?(:result)

        vars = parameters.each_index.map { |i| "x#{i}" }
        goal = "(let x#{vars.size} : Int := #{@expression.source}; #{predicate.source})"
        unless given.nil? && witness.nil?
          goal = guarded_goal(vars, goal, given, witness)
        end
        source = <<~LEAN
          import Std
          theorem specHike (#{vars.join(" ")} : Int) : #{goal} := by
            dsimp only <;> omega
          #print axioms specHike
          #eval IO.println ("SpecHike Lean " ++ Lean.versionString)
        LEAN
        scope = Ractor.make_shareable({ claim: claim, given: given, inputs: parameters }, copy: true)
        warnings = expression.warnings.freeze
        warnings.each { |message| warn "SpecHike: #{message}" }
        proof = Prover.new(lean, timeout).check(source.freeze, scope, warnings)
        Semantics.check!
        proof
      end

      private

      def guarded_goal(vars, goal, given, witness)
        unless given.is_a?(String) && witness.is_a?(Array) && witness.size == vars.size && witness.all?(Integer)
          raise ArgumentError, "Provide a guard and one integer witness per parameter"
        end

        guard = Expression.new(parameters, given).predicate
        raise ArgumentError, "Witness does not satisfy the guard" unless guard.evaluate.call(witness)

        bindings = vars.zip(witness).map { |var, value| "let #{var} : Int := #{value}; " }.join
        "(#{bindings}#{guard.source}) ∧ (#{guard.source} → #{goal})"
      end
    end

    def self.function(*parameters, body:)
      Function.new(parameters, body)
    end
  end
end
