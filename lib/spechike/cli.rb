# frozen_string_literal: true

require "spechike"

module SpecHike
  module CLI
    USAGE = "Usage: spechike install | spechike Model.tla model.cfg"

    def self.run(args, output: $stdout, errors: $stderr)
      case args
      when ["--version"], ["-v"]
        output.puts VERSION
      when ["install"]
        output.puts Jar.install
      when ["--help"], ["-h"]
        output.puts USAGE
      else
        unless args.length == 2
          errors.puts USAGE
          return 2
        end
        result = SpecHike.check(args.first, config: args.last)
        output.puts JSON.pretty_generate(result.to_h)
        return 1 if result.violated?
      end
      0
    rescue Error => e
      errors.puts e.message
      2
    end
  end
end
