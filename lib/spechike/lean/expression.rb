# frozen_string_literal: true

require "ripper"

module SpecHike
  module Lean
    class Expression
      Term = Data.define(:source, :evaluate)
      COMPARISONS = { :== => "=", :!= => "≠", :< => "<", :> => ">", :<= => "≤", :>= => "≥" }.freeze

      attr_reader :references, :warnings

      def initialize(parameters, text)
        raise ArgumentError, "Expected a string expression" unless text.is_a?(String)

        @references = []
        @warnings = []
        @parameters = parameters
        case Ripper.sexp(text)
        in [:program, [node]]
          @node = node
        else
          raise ArgumentError, "Expected one expression"
        end
      end

      def integer(node = @node)
        case node
        in [:@int, /\A(?:0|[1-9][0-9_]*)\z/ => digits, _]
          value = Integer(digits, 10)
          term("(#{value} : Int)") { value }
        in [:vcall, [:@ident, name, _]]
          index = @parameters.index(name.to_sym)
          raise ArgumentError, "Unknown input #{name}" unless index

          @references << name.to_sym
          term("x#{index}") { |inputs| inputs.fetch(index) }
        in [:paren, [inner]]
          integer(inner)
        in [:unary, :-@, inner]
          arg = integer(inner)
          term("(-#{arg.source})") { |inputs| -arg.evaluate.call(inputs) }
        in [:binary, left, (:+ | :-) => op, right]
          combine(integer(left), op, integer(right), op)
        in [:ifop, test, yes, no]
          condition = predicate(test)
          positive = integer(yes)
          negative = integer(no)
          term("(if #{condition.source} then #{positive.source} else #{negative.source})") do |inputs|
            branch = condition.evaluate.call(inputs) ? positive : negative
            branch.evaluate.call(inputs)
          end
        else
          raise ArgumentError, "Unsupported integer expression"
        end
      end

      def predicate(node = @node)
        case node
        in [:paren, [inner]]
          predicate(inner)
        in [:binary, left, op, right] if COMPARISONS.key?(op)
          combine(integer(left), op, integer(right), COMPARISONS.fetch(op))
        in [:binary, left, :"&&", right]
          combine(predicate(left), :&, predicate(right), "∧")
        in [:binary, left, :"||", right]
          combine(predicate(left), :|, predicate(right), "∨")
        else
          raise ArgumentError, "Expected a comparison or Boolean combination of comparisons"
        end
      end

      private

      def combine(left, operator, right, symbol)
        if %i[== >= <=].include?(operator) && left.source == right.source
          @warnings << "Trivial comparison with identical operands"
        end
        term("(#{left.source} #{symbol} #{right.source})") do |inputs|
          left.evaluate.call(inputs).public_send(operator, right.evaluate.call(inputs))
        end
      end

      def term(source, &evaluate)
        Term.new(source.freeze, evaluate.freeze)
      end
    end
    private_constant :Expression
  end
end
