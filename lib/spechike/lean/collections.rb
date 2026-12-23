# frozen_string_literal: true

module SpecHike
  module Lean
    INTEGERS = [Integer].freeze

    module Collections
      private

      def literal(nodes)
        elements = Array(nodes).map { |node| compile(node).expect(Integer) }
        source = "([#{elements.map(&:source).join(", ")}] : List Int)"
        term(INTEGERS, source, elements.flat_map(&:safety)) do |inputs|
          elements.map { |element| element.evaluate.call(inputs) }
        end
      end

      def aggregate(list, op)
        list.expect(INTEGERS)
        source = op == "sum" ? "(List.sum #{list.source})" : "(Int.ofNat (List.length #{list.source}))"
        term(Integer, source, list.safety) { |inputs| list.evaluate.call(inputs).public_send(op) }
      end

      def iterate(list, op, block)
        list.expect(INTEGERS)
        case block
        in [:brace_block | :do_block,
            [:block_var, [:params, [[:@ident, name, _]], nil, nil, nil, nil, nil, nil], false], body]
          body = body[1] if (body in [:bodystmt, _, nil, nil, nil])
          unless body.size == 1 && Semantics.identifier?(name.to_sym) && !@variables.key?(name.to_sym)
            raise ArgumentError, "Expected one expression and a fresh block variable"
          end
        else
          raise ArgumentError, "Expected a one-argument block"
        end
        var = bind(name.to_sym, Integer)
        element = compile(body.first).expect(op == "map" ? Integer : :boolean)
        @variables.delete(name.to_sym)
        checks = element.safety.map { |check| "(∀ #{var} ∈ #{list.source}, #{check})" }
        operation = op == "map" ? "map" : "filter"
        binder = element.source.match?(/\b#{var}\b/) ? var : "_#{var}"
        source = "(List.#{operation} (fun (#{binder} : Int) => #{element.value}) #{list.source})"
        source = "(Int.ofNat (List.length #{source}))" if op == "count"
        term(op == "count" ? Integer : INTEGERS, source, list.safety + checks) do |inputs|
          list.evaluate.call(inputs).public_send(op) { |x| element.evaluate.call(inputs + [x]) }
        end
      end
    end
    private_constant :Collections
  end
end
