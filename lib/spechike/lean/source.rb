# frozen_string_literal: true

module SpecHike
  module Lean
    class Source
      Snapshot = Data.define(:text, :path, :digest)
      attr_reader :names, :identity, :statements

      def initialize(target, name)
        if Module === target && (Symbol === name || String === name)
          @lookup = target
          @name = String === name ? String.instance_method(:to_sym).bind_call(name) : name
          target = current_definition
        elsif Method === target && name.nil?
          @receiver = Lookup.receiver(target)
          @name = Lookup.method_name(target)
          supplied = Lookup.unbind(target)
          target = current_definition
          raise Error, "Ruby method changed before translation" unless Lookup.same_definition?(target, supplied)
        else
          raise ArgumentError, "Pass a bound method or a lookup class and instance method name"
        end
        raise ArgumentError, "Expected an unaliased Ruby method" unless target.original_name == target.name

        @definition = target
        @names = target.parameters.map(&:last).freeze
        @keywords = target.parameters.filter_map { |kind, name| name if kind == :keyreq }.freeze
        unless target.parameters.all? { |kind, name| %i[req keyreq].include?(kind) && name }
          raise ArgumentError, "Only required parameters are supported"
        end

        @snapshot = self.class.extract(target, :method)
        @statements = parse.freeze
        @identity = { method: target.name.to_s, owner: target.owner.to_s, lookup_class: @lookup&.to_s,
                      source_sha256: Digest::SHA256.hexdigest(@snapshot.text) }.freeze
        check!
        freeze
      end

      def check!
        raise Error, "Ruby method changed since translation" unless Lookup.same_definition?(@definition, current_definition)
        return if Digest::SHA256.file(@snapshot.path).hexdigest == @snapshot.digest

        raise ArgumentError, "Ruby source file changed since translation"
      rescue SystemCallError
        raise ArgumentError, "Cannot read Ruby source"
      end

      def self.extract(target, kind)
        iseq = defined?(RubyVM::InstructionSequence) && RubyVM::InstructionSequence.of(target)
        unless iseq&.absolute_path && iseq.to_a[9] == kind
          raise ArgumentError, "Expected file-backed MRI #{kind} source"
        end

        source = File.read(iseq.absolute_path, encoding: "UTF-8")
        if !source.valid_encoding? || possible_refinement?(source)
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
        Snapshot.new(lines.join.freeze, iseq.absolute_path.freeze, Digest::SHA256.hexdigest(source).freeze)
      rescue SyntaxError, SystemCallError, KeyError => e
        raise ArgumentError, "Cannot verify Ruby source (#{e.class})"
      end

      def self.possible_refinement?(source)
        tokens = Ripper.lex(source).reject { |_, event, _, _| event == :on_sp }
        tokens.each_with_index.any? do |(_, event, token, _), index|
          next true if token == "using" && %i[on_ident on_tstring_content].include?(event)
          next false unless event == :on_ident && %w[send __send__].include?(token)

          argument = index + 1
          argument += 1 if tokens.dig(argument, 1) == :on_lparen
          tokens.dig(argument, 1) != :on_symbeg || tokens.dig(argument, 2) != ":" ||
            !%i[on_comma on_rparen].include?(tokens.dig(argument + 2, 1))
        end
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

      def current_definition
        if @lookup
          Lookup.public_instance(@lookup, @name)
        else
          Lookup.unbind(Lookup.bound(@receiver, @name))
        end
      rescue NameError
        raise Error, "Ruby method is no longer public"
      end

      def parse
        case Ripper.sexp(@snapshot.text)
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
          return statements if name.to_sym == @name && positional + labels == names && labels == @keywords
        else
        end
        raise ArgumentError, "Unsupported method signature or body"
      end
    end
    private_constant :Source
  end
end
