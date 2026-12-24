# frozen_string_literal: true

require "spechike"
require "digest/sha2"
require_relative "lean/expression"
require_relative "lean/prover"
require_relative "lean/semantics"
require_relative "lean/source"
require_relative "lean/property"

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

      def initialize(parameters, body, types, source: nil)
        Semantics.check!
        unless (source || parameters.any?) && parameters.uniq == parameters &&
               parameters.all? { |name| Semantics.identifier?(name) }
          raise ArgumentError, "Expected distinct parameter symbols other than result"
        end

        @parameters = parameters.dup.freeze
        unless types.is_a?(Hash) && (types.keys - parameters).empty? && types.values.all? { |t| Expression::TYPES.key?(t) }
          raise ArgumentError, "Invalid parameter types"
        end

        @types = parameters.to_h do |name|
          type = types.fetch(name, Integer)
          [name, type == INTEGERS ? INTEGERS : type]
        end.freeze
        @source = source
        compiler = Expression.new(@types)
        @expression = source ? compiler.method_body(source.statements) : compiler.parse(body)
        freeze
      end

      def check!
        Semantics.check!
        @source&.check!
      end

      def validate!(inputs)
        unless valid?(inputs)
          raise ArgumentError, "Expected #{parameters.size} typed arguments"
        end

        inputs
      end

      def call(*inputs)
        check!
        expression.evaluate.call(validate!(inputs))
      end

      def prove(claim, given: nil, witness: nil, lean: "lean", timeout: 10)
        check!
        expression = Expression.new(types.merge(result: @expression.type))
        predicate = expression.parse(claim).expect(:boolean)
        raise ArgumentError, "The claim must reference result" unless expression.references.include?(:result)

        vars = parameters.each_index.map { |i| "x#{i}" }
        conclusion = (predicate.safety + [predicate.source]).join(" ∧ ")
        goal = (@expression.safety + ["(let x#{vars.size} := #{@expression.value}; #{conclusion})"]).join(" ∧ ")
        obligations = { body: @expression.safety.size, claim: predicate.safety.size, guard: 0 }
        unless given.nil? && witness.nil?
          goal, obligations[:guard] = guarded_goal(vars, goal, given, witness)
        end
        signature = vars.zip(types.values).map do |var, type|
          name = goal.match?(/\b#{var}\b/) ? var : "_#{var}"
          "(#{name} : #{Expression::TYPES.fetch(type)})"
        end.join(" ")
        attempts = ["((try simp_all) <;> (first | omega | grind))"]
        types.values.each_with_index do |type, index|
          next unless type == INTEGERS && goal.match?(/\bx#{index}\b/)

          attempts << "(induction x#{index} <;> simp_all <;> (first | omega | grind))"
        end
        source = <<~LEAN
          import Std
          theorem specHike #{signature} : #{goal} := by
            (try dsimp only) <;> (first | #{attempts.join(" | ")} | omega)
          #print axioms specHike
          #eval IO.println ("SpecHike Lean " ++ Lean.versionString)
        LEAN
        scope = Ractor.make_shareable({ claim: claim, given: given, obligations: obligations, ruby: @source&.identity,
                                       inputs: types.transform_values { |type| Expression::TYPES.fetch(type) },
                                       result: Expression::TYPES.fetch(@expression.type) }, copy: true)
        warnings = expression.warnings.freeze
        warnings.each { |message| warn "SpecHike: #{message}" }
        proof = Prover.new(lean, timeout).check(source.freeze, scope, warnings)
        check!
        proof
      end

      private

      def valid?(values)
        Semantics.plain_array?(values) && values.size == types.size && types.values.zip(values).all? do |type, value|
          if type == INTEGERS
            Semantics.plain_array?(value) && value.all? { |v| Lookup.exact_type?(v, Integer) }
          elsif type == Integer
            Lookup.exact_type?(value, Integer)
          else
            Lookup.exact_type?(value, TrueClass) || Lookup.exact_type?(value, FalseClass)
          end
        end
      end

      def guarded_goal(vars, goal, given, witness)
        unless given.is_a?(String) && valid?(witness)
          raise ArgumentError, "Provide a guard and one typed witness per parameter"
        end

        compiler = Expression.new(types)
        guard = compiler.parse(given).expect(:boolean)
        raise ArgumentError, "Witness does not satisfy the guard" unless guard.evaluate.call(witness)

        bindings = vars.zip(witness, types.values, parameters).filter_map do |var, value, type, name|
          next unless compiler.references.include?(name)

          literal = type == INTEGERS ? "[#{value.map(&:to_s).join(", ")}]" : value.to_s
          "let #{var} : #{Expression::TYPES.fetch(type)} := #{literal}; "
        end.join
        checked = "(#{bindings}#{guard.source}) ∧ (#{guard.source} → #{goal})"
        [(guard.safety + [checked]).join(" ∧ "), guard.safety.size]
      end
    end

    def self.from_method(target, name = nil, **types)
      source = Source.new(target, name)
      raise ArgumentError, "Declare every method parameter" unless (source.names - types.keys).empty?

      Function.new(source.names, nil, types, source: source)
    end

    def self.function(*parameters, body:, types: {})
      Function.new(parameters, body, types)
    end
  end
end
