# frozen_string_literal: true

module SpecHike
  class StateMismatch < Error
    attr_reader :step, :action, :field, :expected, :actual

    def initialize(step, action, field, expected, actual)
      @step = step
      @action = action
      @field = field
      @expected = expected
      @actual = actual
      super("step #{step} #{action} #{field} expected #{expected.inspect}, got #{actual.inspect}")
    end
  end

  class Recorder
    attr_reader :events

    def initialize
      @events = []
      @observers = {}
      yield self if block_given?
    end

    def observe(field, set: false, &reader)
      name = field.to_s
      raise ArgumentError, "Expected a state field" if name.strip.empty? || %w[action context].include?(name)
      raise ArgumentError, "Missing observer for #{name}" unless reader
      if reader.parameters.any? { |type, _| %i[req keyreq].include?(type) }
        raise ArgumentError, "Observers must be callable without arguments"
      end
      raise ArgumentError, "Duplicate observer for #{name}" if @observers.key?(name)
      raise ArgumentError, "Cannot add observations after recording" unless events.empty?

      @observers[name] = set ? -> { Trace.sort_set(reader.call, name, events.length + 1) } : reader
    end

    def fields
      @observers.keys
    end

    def record(action, context: nil)
      raise ArgumentError, "Expected a context hash" unless context.nil? || context.is_a?(Hash)

      event = context ? Trace.event(action, context: context) : Trace.event(action)
      @observers.each do |field, reader|
        event[field] = Trace.snapshot(reader.call, 1)
      end
      events << event
      event
    end
  end

  class Replay
    def initialize
      @handlers = {}
      @recorder = Recorder.new
    end

    def action(name, &handler)
      label = name.to_s
      raise ArgumentError, "Missing handler for #{label}" unless handler
      if handler.parameters.any? { |type, _| %i[req opt rest].include?(type) }
        raise ArgumentError, "Action #{label} takes keyword arguments only"
      end
      raise ArgumentError, "Duplicate handler for #{label}" if @handlers.key?(label)

      @handlers[label] = handler
    end

    def observe(field, set: false, &reader)
      @recorder.observe(field, set: set, &reader)
    end

    def run(events)
      raise Error, "Cannot replay an empty trace" if events.empty?
      raise Error, "Register at least one observer" if @recorder.fields.empty?

      events.each_with_index { |event, index| validate(event, index + 1) }
      events.each_with_index do |event, index|
        action = event.fetch("action")
        arguments = Trace.snapshot(event.fetch("context", {})).transform_keys(&:to_sym)
        @handlers.fetch(action).call(**arguments)
        actual = @recorder.record(action, context: event["context"])
        @recorder.fields.each do |name|
          next if event.fetch(name) == actual.fetch(name)

          raise StateMismatch.new(index + 1, action, name, event.fetch(name), actual.fetch(name))
        end
      end
      @recorder.events
    end

    private

    def validate(event, step)
      action = event.fetch("action")
      position = "step #{step} #{action}"
      handler = @handlers.fetch(action) { raise Error, "#{position} has no handler" }
      fields = event.keys - %w[action context]
      unless fields.sort == @recorder.fields.sort
        raise Error, "#{position} has fields #{fields.inspect}, observing #{@recorder.fields.inspect}"
      end

      context = event.fetch("context", {})
      raise Error, "#{position} needs a context object" unless context.is_a?(Hash)

      parameters = handler.parameters
      required = parameters.filter_map { |type, name| name.to_s if type == :keyreq }
      accepted = parameters.filter_map { |type, name| name.to_s if %i[keyreq key].include?(type) }
      missing = required - context.keys
      extra = context.keys - accepted
      raise Error, "#{position} missing keywords #{missing.inspect}" unless missing.empty?
      return if extra.empty? || parameters.any? { |type, _| type == :keyrest }

      raise Error, "#{position} unexpected keywords #{extra.inspect}"
    end
  end

  private_constant :Replay

  def self.replay(source)
    raise ArgumentError, "Provide a block to register actions and observers" unless block_given?

    events = if source.is_a?(String) || source.respond_to?(:to_path)
               Trace.load(source)
             else
               Trace.normalize(source)
             end
    replay = Replay.new
    yield replay
    replay.run(events)
  end
end
