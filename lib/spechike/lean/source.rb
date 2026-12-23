# frozen_string_literal: true

module SpecHike
  module Lean
    class Source
      attr_reader :statements, :names, :identity, :keywords

      def initialize(target)
        unless (target.is_a?(UnboundMethod) || target.is_a?(Method)) && target.original_name == target.name
          raise ArgumentError, "Expected an unaliased Ruby method"
        end

        @target = target
        @names = target.parameters.map(&:last).freeze
        @keywords = target.parameters.filter_map { |kind, name| name if kind == :keyreq }.freeze
        unless target.parameters.all? { |kind, _| %i[req keyreq].include?(kind) }
          raise ArgumentError, "Only required parameters are supported"
        end

        @text = self.class.extract(target, :method)
        @statements = parse.freeze
        @identity = { method: target.name.to_s, owner: target.owner.to_s,
                      source_sha256: Digest::SHA256.hexdigest(@text) }.freeze
        check!
        freeze
      end

      def check!
        current = if @target.is_a?(Method)
                    @target.receiver.public_method(@target.name)
                  else
                    @target.owner.public_instance_method(@target.name)
                  end
        return if @target == current && @text == self.class.extract(current, :method)

        raise Error, "Ruby method changed since translation"
      rescue NameError
        raise Error, "Ruby method is no longer public"
      end

      def self.extract(target, kind)
        iseq = defined?(RubyVM::InstructionSequence) && RubyVM::InstructionSequence.of(target)
        unless iseq&.absolute_path && iseq.to_a[9] == kind
          raise ArgumentError, "Expected file-backed MRI #{kind} source"
        end

        source = File.read(iseq.absolute_path, encoding: "UTF-8")
        if !source.valid_encoding? || Ripper.lex(source).any? { |_, event, token, _| event == :on_ident && token == "using" }
          raise ArgumentError, "Unsupported encoding or possible refinements"
        end

        compatible = [false, true].any? do |coverage|
          compiled = RubyVM::InstructionSequence.compile(source, iseq.path, iseq.absolute_path, 1,
                                                         coverage_enabled: coverage)
          matches?(compiled, iseq.to_a)
        end
        raise ArgumentError, "Loaded Ruby code does not match the file" unless compatible

        first, column, last, finish = iseq.to_a[4].fetch(:code_location)
        lines = source.lines[(first - 1)..(last - 1)]
        lines[-1] = lines.last.byteslice(0, finish)
        lines[0] = lines.first.byteslice(column..)
        lines.join.freeze
      rescue SyntaxError, SystemCallError, KeyError => e
        raise ArgumentError, "Cannot verify Ruby source (#{e.class})"
      end

      def self.matches?(compiled, target)
        target[5] = target[5].sub(/<top \(required\)>$|<main>$/, "<compiled>") if target[9] == :block
        count = 0
        visit = lambda do |sequence|
          count += 1 if sequence.first_lineno == target[8] && sequence.to_a == target
          sequence.each_child(&visit)
        end
        visit.call(compiled)
        count == 1
      end

      private

      def parse
        case Ripper.sexp(@text)
        in [:program, [[:def, [:@ident, name, _], params, body]]]
        in [:program, [[:defs, [:var_ref, [:@kw, "self", _]], [:@period, ".", _], [:@ident, name, _], params, body]]]
        else
          raise ArgumentError, "Expected a single def or def self.method"
        end
        params = params.last if params.first == :paren
        case [params, body]
        in [[:params, required, nil, nil, nil, keywords, nil, nil], [:bodystmt, statements, nil, nil, nil]]
          positional = Array(required).map { |arg| arg[1].to_sym }
          labels = Array(keywords).map { |label, _| label[1].delete_suffix(":").to_sym }
          statements = [statements] if statements.first.is_a?(Symbol)
          return statements if name.to_sym == @target.name && positional + labels == names && labels == @keywords
        else
        end
        raise ArgumentError, "Unsupported method signature or body"
      end
    end
    private_constant :Source
  end
end
