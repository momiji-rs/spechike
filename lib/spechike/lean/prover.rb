# frozen_string_literal: true

module SpecHike
  module Lean
    class Prover
      MAX_LOG = 1 << 20
      AXIOMS = %w[propext Classical.choice Quot.sound].freeze

      def initialize(lean, timeout)
        raise ArgumentError, "Expected a finite positive timeout" unless timeout.to_f.finite? && timeout.to_f.positive?

        @lean = File.path(lean)
        @lean = File.expand_path(@lean) if @lean.include?(File::SEPARATOR)
        @timeout = timeout.to_f
      end

      def check(source, scope, warnings)
        Dir.mktmpdir("spechike-lean-") do |dir|
          File.write(File.join(dir, "lean-toolchain"), "leanprover/lean4:v4.37.1\n")
          File.write(File.join(dir, "Proof.lean"), source)
          status = run(dir)
          log = File.binread(File.join(dir, "lean.log"), MAX_LOG + 1).to_s
          raise Error, "Lean exceeded the diagnostic limit" if log.bytesize > MAX_LOG

          log = log.dup.force_encoding("UTF-8").scrub.strip
          version = log[/^SpecHike Lean (\d+\.\d+\.\d+)$/, 1]&.freeze
          if status == 1 && log.match?(/^Proof\.lean:3:\d+: error: omega /)
            return ProofResult.new(:unproved, source, log.freeze, version, scope, warnings)
          end

          raise Error, "Unexpected Lean exit #{status.inspect}: #{log.lines.first(10).join}" unless status == 0
          raise Error, "Missing or malformed Lean version report" unless version
          raise Error, "Missing or untrusted Lean axiom report" unless trusted?(log.delete_suffix("\nSpecHike Lean #{version}"))

          ProofResult.new(:proved, source, nil, version, scope, warnings)
        end
      rescue SystemCallError => e
        raise Error, "Cannot run Lean with #{@lean} (#{e.message})"
      end

      private

      def trusted?(log)
        return true if log == "'specHike' does not depend on any axioms"

        match = /\A'specHike' depends on axioms: \[([^\]\n]+)\]\z/.match(log)
        return false unless match

        names = match[1].split(", ", -1)
        names.uniq == names && (names - AXIOMS).empty?
      end

      def run(dir)
        limits = { cpu: @timeout.ceil + 1, fsize: MAX_LOG + 1 }
        limits[:as] = 8 << 30 if RUBY_PLATFORM.include?("linux")
        options = limits.to_h do |key, value|
          [:"rlimit_#{key}", [value, Process.getrlimit(key.to_s.upcase).first].min]
        end
        pid = Process.spawn(@lean, "-j1", "Proof.lean", chdir: dir, in: :close, out: File.join(dir, "lean.log"),
                            err: [:child, :out], pgroup: true, **options)
        waiter = Process.detach(pid)
        return waiter.value.exitstatus if waiter.join(@timeout)

        raise TimeoutError, "Lean did not finish within #{@timeout}s"
      ensure
        if pid
          begin
            Process.kill("KILL", -pid)
          rescue Errno::ESRCH
            # The group may have exited with its leader.
          end
          waiter&.join
        end
      end
    end
    private_constant :Prover
  end
end
