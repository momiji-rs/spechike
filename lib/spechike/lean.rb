# frozen_string_literal: true

require "spechike"
require_relative "lean/expression"

module SpecHike
  module Lean
    class Function
      attr_reader :parameters, :expression

      def initialize(parameters, body)
        unless parameters.any? && parameters.uniq == parameters && parameters.all? do |name|
          name.is_a?(Symbol) && name != :result && /\A[a-z][a-z0-9_]*\z/.match?(name.to_s)
        end
          raise ArgumentError, "Expected distinct parameter symbols other than result"
        end

        @parameters = parameters.dup.freeze
        @expression = Expression.new(@parameters, body).integer
        freeze
      end

      def call(*inputs)
        unless inputs.size == parameters.size && inputs.all?(Integer)
          raise ArgumentError, "Expected #{parameters.size} integer arguments"
        end

        expression.evaluate.call(inputs)
      end
    end

    def self.function(*parameters, body:)
      Function.new(parameters, body)
    end
  end
end
