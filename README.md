# SpecHike

**Formal verification for Ruby developers.**

[![CI](https://github.com/momiji-rs/spechike/actions/workflows/ci.yml/badge.svg)](https://github.com/momiji-rs/spechike/actions/workflows/ci.yml)
[![Gem Version](https://badge.fury.io/rb/spechike.svg)](https://rubygems.org/gems/spechike)

Check a TLA+ model with TLC, then turn its counterexample into a Ruby regression test. SpecHike runs the Java checker in a separate process and returns states, actions and parameters as Ruby data.

## Quick start

Use Ruby 3.2 or later and Java 21. From a checkout of this repository, run

```sh
gem install spechike
spechike install
spechike examples/Stock.tla examples/safe.cfg
spechike examples/Stock.tla examples/unsafe.cfg
ruby examples/replay.rb
```

The guarded model has three reachable states. The unsafe check intentionally exits 1. Its trace shows how two buyers can each order the last unit.

```ruby
require "spechike"

result = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg")
puts result.invariant # Nonnegative
result.replay do |step|
  p [step.name, step.context.fetch("i"), step.before.fetch("stock"), step.after.fetch("stock")]
end
```

Use explicit handlers for actions in a replay. A counterexample is input for a test. Do not evaluate action names as Ruby or trigger real external effects.

## Rails and RSpec

Add `gem "spechike", group: :test, require: false` to the Gemfile. Run `bundle install` and `bundle exec spechike install` in the test environment. Copy the [stock model](examples/Stock.tla) and [safe configuration](examples/safe.cfg) to `spec/formal`.

```ruby
require "rails_helper"
require "spechike"

RSpec.describe "Stock reservations" do
  it "never sells the same unit twice" do
    dir = Rails.root.join("spec/formal")
    SpecHike.check(dir.join("Stock.tla"), config: dir.join("safe.cfg")).verify!
  end
end
```

`verify!` returns the result on success. It raises `SpecHike::Violation` on a counterexample. Inspect `error.result` for the trace. An initial violation has one state and zero steps. Context and state keys are strings.

### Optional RSpec matchers (local prototype)

From this checkout, run `bundle exec rspec spec/stock_spec.rb` after installing
the test dependencies and TLC. See [the full example](spec/stock_spec.rb).
Load the matchers explicitly in an RSpec project with `require "spechike/rspec"`.

```ruby
expect(guarded).to pass_verification
expect(unguarded).to violate_invariant("Nonnegative")

events = unguarded.steps.map do |step|
  { action: step.name, stock: step.after.fetch("stock") }
end
expect(events).to match_trace([{ action: "Buy", stock: 0 }, { action: "Buy", stock: -1 }])
```

Use the same expected trace to check observations collected from Ruby without
starting TLC. The comparison requires equal lengths, order, keys and values.
It reports the first difference, for example `step 2 Buy stock expected -1, got 0`.
Choose the fields explicitly, normalize identifiers and sort sets on both sides.
When reading JSON, use string keys in your observations too. A trace only
checks the recorded observations. For a violation at initialization the trace
is empty, so inspect `result.states.first` separately.

## What the result means

| Outcome | Ruby | CLI |
| --- | --- | --- |
| Search completed without a reported error | `result.passed?` | JSON, exit 0 |
| Invariant violated | `result.violated?` | JSON, exit 1 |
| Invalid input, deadlock, unsupported outcome or execution failure | `SpecHike::Error` | stderr, exit 2 |

TLC explores the model under the bounds and assumptions in your configuration. A passing check cannot prove an arbitrary Ruby implementation correct. The [replay example](examples/replay.rb) compares a separate Ruby implementation to the trace.

The [refund example](examples/Refund.tla) checks five ordered balances of zero to two cents and all legal requests. That gives 1,458 inputs. The [original rule](examples/original.cfg) can round two half-cent shares up and allocate two cents for a one-cent request. The [bounded rule](examples/bounded.cfg) reserves enough capacity for later shares and passes all 8,748 reachable states. Both models start with known balances.

## Runtime

* Run only trusted models. The temporary directory isolates output but does not sandbox specifications. Each run copies sibling `.tla` files and the selected config.
* The explicit install command downloads [TLC 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0). SpecHike checks its SHA-256 before installation and every run. The JAR is cached under `$XDG_CACHE_HOME/spechike` or `~/.cache/spechike`. Set `TLC_JAR` for an offline copy and `TLC_JAVA` for an absolute Java executable path.
* Each call starts one JVM with a 512 MiB heap and one TLC worker. The default 30-second deadline kills the JVM and raises `SpecHike::TimeoutError`. Pass `timeout: 120` for a longer check. Use a test or CI job outside the web request path.
* Requiring the gem does not start Java or access the network. TLC is distributed separately.

## Development

```sh
bundle install
bundle exec spechike install
COVERAGE=1 bundle exec rake test
bash script/check-package
```

CI tests Ruby 3.2 through 4.0 on Linux and Ruby 3.4 on macOS. SimpleCov requires at least 95% line coverage and 90% branch coverage on Ruby 3.4. Download the HTML report from the coverage artifact. The package job installs the built gem into a clean directory and checks all three exit codes.

## Releases

[Run the release workflow](https://github.com/momiji-rs/spechike/actions/workflows/release.yml) manually on `main` to test the RubyGems OIDC exchange without publishing. The workflow runs CI, verifies the package and requests a short-lived credential in the `release` environment. No stored RubyGems API key is needed.

To publish, merge the version bump and changelog into `main`, then push a matching `vMAJOR.MINOR.PATCH` tag. The release workflow checks that the tagged commit belongs to `main` and that the version matches. It pushes the exact gem tested by CI.

## License

[MIT](LICENSE)
