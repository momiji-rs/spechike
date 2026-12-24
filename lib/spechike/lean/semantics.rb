# frozen_string_literal: true

module SpecHike
  module Lean
    module Semantics
      EQUALITY_OWNERS = { Integer => Numeric, Array => Array, TrueClass => Kernel, FalseClass => Kernel }.freeze
      OPERATIONS = {
        Integer => %i[+ - -@ * / % abs == != > >= < <= <=> to_s public_send eql?],
        TrueClass => %i[& | == != ! to_s public_send eql?], FalseClass => %i[& | == != ! to_s public_send eql?],
        Array => %i[fetch + zip each map select count sum min max length size == != all? join public_send eql?]
      }.freeze

      module_function

      def check!
        OPERATIONS.each do |type, names|
          names.each do |name|
            method = type.public_instance_method(name)
            location = method.source_location&.first
            next if method.owner.equal?(owner_for(type, name)) && method.original_name == name &&
                    [nil, "<internal:numeric>", "<internal:array>"].include?(location)

            raise Error, "Unsupported replacement of #{type}##{name}"
          end
        end
      rescue NameError => e
        raise Error, "Missing standard operation: #{e.message}"
      end

      def owner_for(type, name)
        return EQUALITY_OWNERS.fetch(type) if name == :eql?
        return Kernel if name == :public_send
        return BasicObject if %i[! !=].include?(name) || (name == :== && [TrueClass, FalseClass].include?(type))

        type
      end

      def plain_array?(value)
        return false unless Kernel.instance_method(:instance_of?).bind_call(value, Array)

        singleton = Kernel.instance_method(:singleton_class).bind_call(value)
        chain = Module.instance_method(:ancestors).bind_call(singleton)
        return false unless chain.first.equal?(singleton) && chain.drop(1) == Array.ancestors
        return false unless Module.instance_method(:instance_methods).bind_call(singleton, false).empty?
        return false unless Module.instance_method(:private_instance_methods).bind_call(singleton, false).empty?

        public_method = Module.instance_method(:public_method_defined?)
        OPERATIONS.fetch(Array).all? { |name| public_method.bind_call(singleton, name) }
      end

      def identifier?(name)
        return false unless name.is_a?(Symbol) && name != :result && /\A[a-z][a-z0-9_]*\z/.match?(name.to_s)

        Ripper.sexp(name.to_s) in [:program, [[:vcall, [:@ident, _, _]]]]
      end
    end
    private_constant :Semantics
  end
end
