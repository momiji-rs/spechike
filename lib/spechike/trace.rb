# frozen_string_literal: true

module SpecHike
  module Trace
    module_function

    def project(result, *fields, sets: [], scenario: false, &label)
      ordered = fields.map(&:to_s)
      unordered = Array(sets).map(&:to_s)
      names = ordered + unordered
      raise ArgumentError, "Duplicate trace field" unless names.uniq == names
      raise ArgumentError, "Reserved trace field" if names.intersect?(%w[action context])

      events = result.replay.with_index(1).map do |step, index|
        values = {}
        values["context"] = step.context unless label || step.context.empty?
        values.merge!(project_state(step.after, names, unordered, index, step.name))
        event(label ? label.call(step) : step.name, **values)
      end
      return events unless scenario

      initial = project_state(result.states.fetch(0), names, unordered, 0, nil)
      Scenario.new(invariant: result.invariant, initial: initial, events: events)
    end

    def project_state(state, names, unordered, index, action)
      names.to_h do |name|
        value = state.fetch(name) do
          position = action ? "Step #{index} #{action}" : "Initial state"
          raise Error, "#{position} missing field #{name}"
        end
        [name, unordered.include?(name) ? sort_set(value, name, index) : value]
      end
    end

    def event(action, **fields)
      raise ArgumentError, "Expected a nonempty action name" unless valid_action?(action)
      raise ArgumentError, "Reserved trace field action" if fields.key?(:action) || fields.key?("action")

      snapshot({ "action" => action }.merge(fields))
    end

    def load(path)
      read(path) { |data| normalize(data) }
    end

    def read(path, kind: "trace")
      yield JSON.parse(File.read(path))
    rescue SystemCallError, JSON::ParserError, Error => e
      raise Error, "Cannot load #{kind} #{path} (#{e.message})"
    end

    def write(path, events)
      data = JSON.pretty_generate(normalize(events))
      File.write(path, "#{data}\n")
    rescue SystemCallError, JSON::GeneratorError, Error => e
      raise Error, "Cannot write trace #{path} (#{e.message})"
    end

    def normalize(input)
      events = snapshot(input)
      raise Error, "Expected a JSON array of events" unless events.is_a?(Array)

      events.each_with_index do |row, index|
        unless row.is_a?(Hash) && valid_action?(row["action"])
          raise Error, "Expected an event with a nonempty action at step #{index + 1}"
        end
      end
    end

    def valid_action?(name)
      name.is_a?(String) && !name.strip.empty?
    end

    def sort_set(value, name, index)
      raise Error, "Expected an array for set #{name} at step #{index}" unless value.is_a?(Array)

      value.sort
    rescue ArgumentError
      raise Error, "Incomparable members in set #{name} at step #{index}"
    end

    def freeze_tree(value)
      case value
      when Array then value.each { |item| freeze_tree(item) }
      when Hash then value.each_value { |item| freeze_tree(item) }
      end
      value.freeze
    end

    def snapshot(value, depth = 0)
      copy_value(value, depth, plain: false)
    end

    def model_snapshot(value)
      freeze_tree(copy_value(value, 0, plain: true))
    end

    def copy_value(value, depth, plain:)
      raise Error, "Trace nesting exceeds the JSON limit" if depth > 100

      case value
      when Hash
        if plain && (!value.instance_of?(Hash) || value.compare_by_identity? || value.default_proc || !value.default.nil?)
          raise Error, "Model hashes must use ordinary keys and a nil default"
        end

        copy = {}
        Hash.instance_method(:each_pair).bind_call(value) do |key, item|
          raise Error, "Expected a string or symbol key" unless key.is_a?(String) || key.is_a?(Symbol)
          name = plain && key.is_a?(String) ? String.new(key).freeze : key.to_s
          raise Error, "Duplicate trace key #{name}" if copy.key?(name)

          copy[name] = copy_value(item, depth + 1, plain: plain)
        end
        copy
      when Array then Array.instance_method(:map).bind_call(value) { |item| copy_value(item, depth + 1, plain: plain) }
      when String then plain ? String.new(value) : value.dup
      when Integer, TrueClass, FalseClass, NilClass then value
      when Float
        raise Error, "Non-finite trace number" unless value.finite?

        value
      else
        raise Error, "Unsupported trace value #{value.class}"
      end
    end

    private_class_method :valid_action?, :copy_value
  end
end
