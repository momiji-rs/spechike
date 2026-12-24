# frozen_string_literal: true

require "spechike/lean"

module SpecHike
  module Lean
    module Expectation
      module_function

      def read(block, target, receiver)
        unless target.parameters.all? { |kind, _| kind == :req }
          raise ArgumentError, "Use claim: for keyword methods"
        end

        text = Source.extract(block, :block).text
        case Ripper.sexp("proof #{text}")
        in [:program, [[:method_add_block, _, [:do_block | :brace_block, params, body]]]]
          body = body[1] if (body in [:bodystmt, _, nil, nil, nil])
          names = target.parameters.map { |_, name| name.to_s }
          validate_parameters(params, names)
          matcher(body, receiver, target.name.to_s, names)
        else
          raise ArgumentError, "Expected a literal proof block"
        end
      end

      def validate_parameters(params, names)
        return if params.nil? && names.empty?

        case params
        in [:block_var, [:params, args, nil, nil, nil, nil, nil, nil], false] if Array(args).map { |a| a[1] } == names
          return
        else
          raise ArgumentError, "Proof parameters must match the method"
        end
      end

      def matcher(body, receiver, method, names)
        case body
        in [[:command_call, [:method_add_arg, [:fcall, [:@ident, "expect", _]], [:arg_paren, [:args_add_block, [call], false]]],
             [:@period, ".", _], [:@ident, "to", _], [:args_add_block, [predicate], false]]]
          validate_call(call, receiver, method, names)
        else
          raise ArgumentError, "Expected exactly one expect(...).to statement"
        end
        case predicate
        in [:binary, [:vcall, [:@ident, "be", _]], :>= | :> | :<= | :< | :== => op, rhs]
          "result #{op} #{operand(rhs, names)}"
        in [:method_add_arg, [:fcall, [:@ident, "eq", _]], [:arg_paren, [:args_add_block, [rhs], false]]]
          "result == #{operand(rhs, names)}"
        else
          raise ArgumentError, "Expected a comparison or eq matcher"
        end
      end

      def validate_call(call, receiver, method, names)
        invocation, arguments = case call
                                in [:method_add_arg, inner, [:arg_paren, nil]]
                                  [inner, []]
                                in [:method_add_arg, inner, [:arg_paren, [:args_add_block, args, false]]]
                                  [inner, args.map { |arg| operand(arg, names) }]
                                else
                                  [call, []]
                                end
        if (invocation in [:call, [:vcall, [:@ident, ^receiver, _]], [:@period, ".", _], [:@ident, ^method, _]])
          return if arguments == names
        end
        raise ArgumentError, "Expected #{receiver}.#{method} with the original positional arguments"
      end

      def operand(node, names)
        case node
        in [:@int, digits, _]
          digits
        in [:unary, :-@, [:@int, digits, _]]
          "-#{digits}"
        in [:var_ref, [:@kw, "true" | "false" => keyword, _]]
          keyword
        in [:var_ref, [:@ident, name, _]] if names.include?(name)
          name
        in [:binary, left, :+ | :- | :* => op, right]
          "(#{operand(left, names)} #{op} #{operand(right, names)})"
        else
          raise ArgumentError, "Unsupported expectation operand"
        end
      end
    end
  end
end
