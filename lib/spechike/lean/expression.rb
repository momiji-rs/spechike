# frozen_string_literal: true

require "ripper"
require_relative "collections"

module SpecHike
  module Lean
    Term = Data.define(:type, :source, :evaluate, :safety) do
      def expect(expected)
        raise ArgumentError, "Expected #{expected}, got #{type}" unless type == expected

        self
      end

      def requiring(condition)
        safety.map { |check| "(#{condition} → #{check})" }
      end

      def value
        type == :boolean ? "(decide #{source})" : source
      end
    end
    private_constant :Term

    class Expression
      include Collections

      COMPARISONS = { :== => "=", :!= => "≠", :< => "<", :> => ">", :<= => "≤", :>= => "≥" }.freeze
      TYPES = { Integer => "Int", INTEGERS => "List Int", boolean: "Bool" }.freeze

      attr_reader :references, :warnings

      def initialize(types)
        @references = []
        @warnings = []
        @variables = {}
        types.each { |name, type| bind(name, type) }
      end

      def parse(text)
        raise ArgumentError, "Expected a string expression" unless text.is_a?(String)

        case Ripper.sexp(text)
        in [:program, [node]]
          compile(node)
        else
          raise ArgumentError, "Expected one expression"
        end
      end

      def method_body(statements)
        statements = statements.reject { |node| node == [:void_stmt] }
        @method = true
        locals = statements[0...-1].map do |statement|
          case statement
          in [:assign, [:var_field, [:@ident, name, _]], node] if !@variables.key?(name.to_sym)
            value = compile(node)
            [bind(name.to_sym, value.type), value]
          else
            raise ArgumentError, "Expected a single assignment to a fresh local"
          end
        end
        result = compile(statements.last)
        locals.reverse_each do |var, value|
          result = binding_term(var, value, result)
        end
        result
      end

      private

      def binding_term(var, value, body)
        scope = lambda do |source|
          source.match?(/\b#{var}\b/) ? "(let #{var} := #{value.value}; #{source})" : source
        end
        checks = value.safety + body.safety.map(&scope)
        term(body.type, scope.call(body.source), checks) do |inputs|
          body.evaluate.call(inputs + [value.evaluate.call(inputs)])
        end
      end

      def bind(name, type)
        index = @variables.size
        var = "x#{index}"
        @variables[name] = term(type, type == :boolean ? "(#{var} = true)" : var) { |inputs| inputs.fetch(index) }
        var
      end

      def compile(node)
        case node
        in [:@int, /\A(?:0|[1-9][0-9_]*)\z/ => digits, _]
          value = Integer(digits, 10)
          term(Integer, "(#{value} : Int)") { value }
        in [:var_ref, [:@kw, "true", _]]
          term(:boolean, "True") { true }
        in [:var_ref, [:@kw, "false", _]]
          term(:boolean, "False") { false }
        in [:vcall | :var_ref, [:@ident, name, _]]
          raise ArgumentError, "Unexpected method dispatch" if @method && node.first == :vcall

          @references << name.to_sym
          @variables.fetch(name.to_sym) { raise ArgumentError, "Unknown input #{name}" }
        in [:paren, [inner]]
          compile(inner)
        in [:unary, :-@, inner]
          arg = compile(inner).expect(Integer)
          term(Integer, "(-#{arg.source})", arg.safety) { |inputs| -arg.evaluate.call(inputs) }
        in [:unary, :!, inner]
          arg = compile(inner).expect(:boolean)
          term(:boolean, "(¬ #{arg.source})", arg.safety) { |inputs| !arg.evaluate.call(inputs) }
        in [:call, inner, [:@period, ".", _], [:@ident, "abs", _]]
          arg = compile(inner).expect(Integer)
          term(Integer, "(Int.ofNat (Int.natAbs #{arg.source}))", arg.safety) { |inputs| arg.evaluate.call(inputs).abs }
        in [:call, [:array, [a, b]], [:@period, ".", _], [:@ident, "min" | "max" => op, _]]
          left = compile(a).expect(Integer)
          right = compile(b).expect(Integer)
          term(Integer, "(#{op} #{left.source} #{right.source})", left.safety + right.safety) do |inputs|
            [left.evaluate.call(inputs), right.evaluate.call(inputs)].public_send(op)
          end
        in [:array, nodes]
          literal(nodes)
        in [:call, inner, [:@period, ".", _], [:@ident, "sum" | "length" | "size" | "count" => op, _]]
          aggregate(compile(inner), op)
        in [:method_add_block, [:call, inner, [:@period, ".", _], [:@ident, "map" | "select" | "count" => op, _]], block]
          iterate(compile(inner), op, block)
        in [:binary, left, op, right]
          combine(compile(left), op, compile(right))
        in [:if, test, yes, [:else, no]]
          compile([:ifop, test, branch_expression(yes), branch_expression(no)])
        in [:ifop, test, yes, no]
          condition = compile(test).expect(:boolean)
          positive = compile(yes)
          negative = compile(no).expect(positive.type)
          checks = condition.safety + positive.requiring(condition.source) + negative.requiring("¬ #{condition.source}")
          term(positive.type, "(if #{condition.source} then #{positive.source} else #{negative.source})", checks) do |inputs|
            branch = condition.evaluate.call(inputs) ? positive : negative
            branch.evaluate.call(inputs)
          end
        else
          raise ArgumentError, "Unsupported expression"
        end
      end

      def branch_expression(statements)
        expressions = statements.reject { |node| node == [:void_stmt] }
        raise ArgumentError, "Expected one expression per branch" unless expressions.size == 1

        expressions.first
      end

      def combine(left, op, right)
        right.expect(left.type)
        case op
        when :"&&", :"||"
          left.expect(:boolean)
          conjunction = op == :"&&"
          checks = left.safety + right.requiring(conjunction ? left.source : "¬ #{left.source}")
          return term(:boolean, "(#{left.source} #{conjunction ? "∧" : "∨"} #{right.source})", checks) do |inputs|
            first = left.evaluate.call(inputs)
            first == conjunction ? right.evaluate.call(inputs) : first
          end
        when :/, :%
          left.expect(Integer)
          operation = op == :/ ? "Int.fdiv" : "Int.fmod"
          checks = left.safety + right.safety + ["(#{right.source} ≠ (0 : Int))"]
          return term(Integer, "(#{operation} #{left.source} #{right.source})", checks) do |inputs|
            left.evaluate.call(inputs).public_send(op, right.evaluate.call(inputs))
          end
        when :+, :-, :*
          left.expect(Integer)
          type = Integer
          symbol = op
        else
          symbol = COMPARISONS.fetch(op) { raise ArgumentError, "Unsupported operator #{op}" }
          left.expect(Integer) unless %i[== !=].include?(op)
          type = :boolean
          if %i[== >= <=].include?(op) && left.source == right.source
            @warnings << "Trivial comparison with identical operands"
          end
        end
        term(type, "(#{left.value} #{symbol} #{right.value})", left.safety + right.safety) do |inputs|
          left.evaluate.call(inputs).public_send(op, right.evaluate.call(inputs))
        end
      end

      def term(type, source, safety = [], &evaluate)
        Term.new(type, source.freeze, evaluate.freeze, safety.map(&:freeze).freeze)
      end
    end
    private_constant :Expression
  end
end
