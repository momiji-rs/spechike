# frozen_string_literal: true

module SpecHike
  module Lean
    class Prover
      AXIOMS = %w[propext Classical.choice Quot.sound].freeze

      def initialize(lean, timeout)
        raise ArgumentError, "Expected a finite positive timeout" unless timeout.to_f.finite? && timeout.to_f.positive?

        @lean = File.path(lean)
        @lean = File.expand_path(@lean) if @lean.include?(File::SEPARATOR)
        @timeout = timeout.to_f
      end

      def check(source)
        Dir.mktmpdir("spechike-lean-") do |dir|
          File.write(File.join(dir, "lean-toolchain"), "leanprover/lean4:v4.37.1\n")
          File.write(File.join(dir, "Proof.lean"), source)
          status = run(dir)
          log = File.read(File.join(dir, "lean.log"), encoding: "UTF-8").scrub.strip
          if status == 1 && log.match?(/^Proof\.lean:3:\d+: error: omega /)
            return ProofResult.new(:unproved, source, log.freeze)
          end

          raise Error, "Unexpected Lean exit #{status.inspect}: #{log.lines.first(10).join}" unless status == 0
          raise Error, "Missing or untrusted Lean axiom report" unless trusted?(log)

          ProofResult.new(:proved, source, nil)
        end
      rescue SystemCallError => e
        raise Error, "Cannot run Lean with #{@lean} (#{e.message})"
      end

      private

      def trusted?(log)
        return true if log == "'specHike' does not depend on any axioms"

        match = /\A'specHike' depends on axioms: \[([^\]\n]+)\]\z/.match(log)
        match && (match[1].split(", ") - AXIOMS).empty?
      end

      def run(dir)
        pid = Process.spawn(@lean, "Proof.lean", chdir: dir, in: :close, out: File.join(dir, "lean.log"), err: [:child, :out])
        waiter = Process.detach(pid)
        return waiter.value.exitstatus if waiter.join(@timeout)

        raise TimeoutError, "Lean did not finish within #{@timeout}s"
      ensure
        if waiter&.alive?
          begin
            Process.kill("KILL", pid)
          rescue Errno::ESRCH
            # The process can exit between the deadline and the signal.
          end
          waiter.join
        end
      end
    end
    private_constant :Prover
  end
end
