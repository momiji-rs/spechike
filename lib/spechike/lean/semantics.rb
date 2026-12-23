# frozen_string_literal: true

module SpecHike
  module Lean
    module Semantics
      OPERATIONS = {
        Integer => %i[+ - -@ * / % abs == != > >= < <= <=> to_s public_send],
        TrueClass => %i[& | == != ! to_s public_send], FalseClass => %i[& | == != ! to_s public_send],
        Array => %i[fetch + map select count sum min max length size == != all? join public_send]
      }.freeze

      module_function

      def check!
        OPERATIONS.each do |type, names|
          names.each do |name|
            method = type.public_instance_method(name)
            owner = if name == :public_send
                      Kernel
                    elsif %i[! !=].include?(name) || (name == :== && [TrueClass, FalseClass].include?(type))
                      BasicObject
                    else
                      type
                    end
            location = method.source_location&.first
            next if method.owner.equal?(owner) && method.original_name == name &&
                    [nil, "<internal:numeric>", "<internal:array>"].include?(location)

            raise Error, "Unsupported replacement of #{type}##{name}"
          end
        end
      rescue NameError => e
        raise Error, "Missing standard operation: #{e.message}"
      end

      def identifier?(name)
        return false unless name.is_a?(Symbol) && name != :result && /\A[a-z][a-z0-9_]*\z/.match?(name.to_s)

        Ripper.sexp(name.to_s) in [:program, [[:vcall, [:@ident, _, _]]]]
      end
    end
    private_constant :Semantics
  end
end
