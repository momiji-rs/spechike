# frozen_string_literal: true

module SpecHike
  module Trace
    module_function

    def project(result, *fields, sets: [], &label)
      ordered = fields.map(&:to_s)
      unordered = Array(sets).map(&:to_s)
      names = ordered + unordered
      raise ArgumentError, "Duplicate trace field" unless names.uniq == names
      raise ArgumentError, "Reserved trace field" if names.intersect?(%w[action context])

      result.replay.with_index(1).map do |step, index|
        values = {}
        values["context"] = step.context unless label || step.context.empty?
        names.each do |name|
          value = step.after.fetch(name) { raise Error, "Step #{index} #{step.name} missing field #{name}" }
          values[name] = unordered.include?(name) ? sort_set(value, name, index) : value
        end
        event(label ? label.call(step) : step.name, **values)
      end
    end

    def event(action, **fields)
      raise ArgumentError, "Expected a nonempty action name" unless valid_action?(action)
      raise ArgumentError, "Reserved trace field action" if fields.key?(:action) || fields.key?("action")

      snapshot({ "action" => action }.merge(fields))
    end

    def load(path)
      validate(snapshot(JSON.parse(File.read(path))))
    rescue SystemCallError, JSON::ParserError, Error => e
      raise Error, "Cannot load trace #{path} (#{e.message})"
    end

    def write(path, events)
      data = JSON.pretty_generate(validate(snapshot(events)))
      File.write(path, "#{data}\n")
    rescue SystemCallError, JSON::GeneratorError, Error => e
      raise Error, "Cannot write trace #{path} (#{e.message})"
    end

    def validate(events)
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

    def snapshot(value, depth = 0)
      raise Error, "Trace nesting exceeds the JSON limit" if depth > 100

      case value
      when Hash
        value.each_with_object({}) do |(key, item), copy|
          raise Error, "Expected a string or symbol key" unless key.is_a?(String) || key.is_a?(Symbol)
          raise Error, "Duplicate trace key #{key}" if copy.key?(key.to_s)

          copy[key.to_s] = snapshot(item, depth + 1)
        end
      when Array then value.map { |item| snapshot(item, depth + 1) }
      when String then value.dup
      when Integer, TrueClass, FalseClass, NilClass then value
      when Float
        raise Error, "Non-finite trace number" unless value.finite?

        value
      else
        raise Error, "Unsupported trace value #{value.class}"
      end
    end

    private_class_method :validate, :valid_action?, :sort_set, :snapshot
  end
end
