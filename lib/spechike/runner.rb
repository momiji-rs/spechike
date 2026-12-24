# frozen_string_literal: true

module SpecHike
  class Runner
    def self.check_with_digest(model, config:, jar: Jar.path, java: ENV.fetch("TLC_JAVA", "java"), timeout: 30, graph: false)
      new(jar, java, timeout, graph: graph).check_with_digest(File.expand_path(model), File.expand_path(config))
    end

    def initialize(jar, java, timeout, graph: false)
      raise ArgumentError, "timeout must be finite and positive" unless timeout.to_f.finite? && timeout.to_f.positive?

      @jar = File.expand_path(jar)
      @graph = graph
      @java = java
      @timeout = timeout.to_f
    end

    def check(model, config)
      check_with_digest(model, config).first
    end

    def check_with_digest(model, config)
      name = File.basename(model)
      raise Error, "Expected a TLA+ module file" unless /\A[A-Za-z][A-Za-z0-9_]*\.tla\z/.match?(name)
      [model, config].each { |path| raise Error, "Missing file #{path}" unless File.file?(path) }

      Dir.mktmpdir("spechike-") do |dir|
        Dir.glob("*.tla", base: File.dirname(model)).each do |file|
          FileUtils.cp(File.join(File.dirname(model), file), dir)
        end
        FileUtils.cp(config, File.join(dir, "model.cfg"))
        snapshot = File.join(dir, "tlc.jar")
        digest = Jar.verified_sha256!(@jar, snapshot: snapshot)
        status = run(dir, File.basename(name, ".tla"), snapshot)
        [parse(status, File.read(File.join(dir, "tlc.log")), dir), digest]
      end
    rescue SystemCallError => e
      raise Error, "Cannot run TLC with #{@java} (#{e.message})"
    end

    private

    def run(dir, name, snapshot)
      main = @graph ? File.expand_path("GraphWriter.java", __dir__) : "tlc2.TLC"
      args = [@java, "-Xmx512m", "-XX:+UseParallelGC", "-cp", snapshot, main,
              "-workers", "1", "-config", "model.cfg", "-dumpTrace", "json", "trace.json", name]
      pid = Process.spawn(*args, chdir: dir, in: :close, out: File.join(dir, "tlc.log"), err: [:child, :out])
      waiter = Process.detach(pid)
      return waiter.value.exitstatus if waiter.join(@timeout)

      raise TimeoutError, "TLC did not finish within #{@timeout}s"
    ensure
      if waiter&.alive?
        begin
          Process.kill("KILL", pid)
        rescue Errno::ESRCH
          # The JVM can exit between the deadline and the signal.
        end
        waiter.join
      end
    end

    def parse(status, log, dir)
      distinct, queued = log.scan(/^[\d,]+ states generated, ([\d,]+) distinct states found, ([\d,]+) states left on queue\./).last
      count = distinct&.delete(",")&.to_i
      if status == 0 && count && log.include?("Model checking completed. No error has been found.")
        raise Error, "Incomplete TLC graph (#{queued} states left on queue)" if queued != "0"

        graph = StateGraph.read_tlc(File.join(dir, "graph.ndjson"), count) if @graph
        return Result.passed(count, graph: graph)
      end

      trace = File.join(dir, "trace.json")
      invariant = log[/^Error: Invariant (\w+) is violated(?:\.| by the initial state:)$/, 1]
      unless status == 12 && invariant && File.file?(trace)
        raise Error, "Unexpected TLC exit #{status.inspect}\n#{log.lines.last(20).join}"
      end

      example = JSON.parse(File.read(trace)).fetch("counterexample")
      states = example.fetch("state").map { |pair| pair.fetch(1) }
      steps = example.fetch("action").map do |from, action, to|
        Step.new(action.fetch("name"), action.fetch("context", {}), from.fetch(1), to.fetch(1))
      end
      unless states.size == steps.size + 1 && steps.each_with_index.all? { |s, i| s.before == states[i] && s.after == states[i + 1] }
        raise Error, "Incomplete TLC counterexample"
      end

      Result.new(:violated, count, invariant, states, steps)
    rescue JSON::ParserError, KeyError, IndexError, TypeError, NoMethodError => e
      raise Error, "Invalid TLC trace (#{e.message})"
    end
  end
end
