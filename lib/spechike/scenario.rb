# frozen_string_literal: true

module SpecHike
  Scenario = Data.define(:invariant, :initial, :events) do
    def initialize(invariant:, initial:, events:)
      unless invariant.is_a?(String) && !invariant.strip.empty?
        raise Error, "Expected a nonempty invariant name"
      end

      initial = Trace.snapshot(initial)
      fields = initial.is_a?(Hash) ? initial.keys.sort : []
      if fields.empty? || fields.intersect?(%w[action context]) || fields.any? { |key| key.strip.empty? }
        raise Error, "Expected an initial state with observable fields"
      end

      events = Trace.normalize(events)
      events.each_with_index do |event, index|
        unless (event.keys - %w[action context]).sort == fields
          raise Error, "Step #{index + 1} fields differ from the initial state"
        end
        raise Error, "Step #{index + 1} needs a context object" unless event.fetch("context", {}).is_a?(Hash)
      end
      super(invariant: invariant.dup.freeze, initial: freeze_tree(initial), events: freeze_tree(events))
    end

    def self.parse(data)
      unless data.is_a?(Hash) && data.keys.sort == %w[events initial invariant]
        raise Error, "Expected a scenario with invariant, initial and events"
      end

      new(invariant: data["invariant"], initial: data["initial"], events: data["events"])
    end

    def self.load(path)
      Trace.read(path, kind: "scenario") { |data| parse(data) }
    end

    def write(path)
      data = JSON.pretty_generate(to_h)
      File.write(path, "#{data}\n")
    rescue SystemCallError, JSON::GeneratorError, Error => e
      raise Error, "Cannot write scenario #{path} (#{e.message})"
    end

    private

    def freeze_tree(value)
      case value
      when Array then value.each { |item| freeze_tree(item) }
      when Hash then value.each_value { |item| freeze_tree(item) }
      end
      value.freeze
    end
  end
end
