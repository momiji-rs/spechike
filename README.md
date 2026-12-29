# SpecHike

**Formal verification for Ruby developers.**

[![CI](https://github.com/momiji-rs/spechike/actions/workflows/ci.yml/badge.svg)](https://github.com/momiji-rs/spechike/actions/workflows/ci.yml)
[![Gem Version](https://badge.fury.io/rb/spechike.svg)](https://rubygems.org/gems/spechike)

Check finite inputs and state machines in Ruby, explore TLA+ models with TLC and replay counterexamples in your tests.

## Quick start

Install the gem with `gem install spechike`. Ruby 3.2 or later is enough for
finite input checks, Ruby state exploration and replay. Only TLC requires Java.
The optional [typed prover](#prove-an-integer-function) uses Lean 4.
SpecHike has no runtime gem dependencies.

| Question | Operation | Scope of a successful check |
| --- | --- | --- |
| Does each rule hold whenever it applies? | `exhaustive` or `verify` | Every applicable case in the declared domains, at least one per rule |
| Can a safety property fail? | `explore` or TLC via `check` | Reachable states of the specified finite model, subject to its assumptions |
| Does an implementation follow the model? | `conform` | Initial states and one shortest prefix plus each reachable edge |
| Is a property universal? | `Lean.function` or `Lean.from_method`, then `prove` | All inputs of the declared types satisfying the guard in the translation |

### Check finite inputs in Ruby

A checkout subtracts the requested quantity from stock. Try all 30 combinations
of stock and order size to see when the balance goes negative.

```ruby
require "spechike"

result = SpecHike.exhaustive(stock: 0..5, order: 1..5) do |stock:, order:|
  remaining = stock - order
  { Nonnegative: remaining >= 0 }
end

p result.checked                              # 30
p result.failed_cases                         # 15
p result.counterexamples.fetch("Nonnegative") # {stock: 0, order: 1}
```

The first failure is an order for one unit with no stock. To test a fix,
keep all 30 inputs and check the rejection path too.

```ruby
result = SpecHike.exhaustive(stock: 0..5, order: 1..5) do |stock:, order:|
  remaining = order <= stock ? stock - order : stock
  { Nonnegative: remaining >= 0, RejectedUnchanged: SpecHike.when(order > stock) { remaining == stock } }
end

result.verify!
p result.applicable # {"Nonnegative"=>30, "RejectedUnchanged"=>15}
```

Use `SpecHike.when` directly as a named verdict. It evaluates the block only
when its condition is true. Both condition and assertion must be booleans.
An ordinary boolean applies to every case. An implication written with
`||` hides how often its conclusion ran.

If a lower-level operation only receives approved orders, generate its
domain from the available stock. This narrower check excludes rejection.

```ruby
result = SpecHike.exhaustive(stock: 0..5, order: ->(stock:) { 1..stock }) do |stock:, order:|
  { Nonnegative: stock - order >= 0 }
end

result.verify!
p result.checked # 15
```

The [refund example](examples/exhaustive.rb) checks four properties of two
rounding rules. Run `ruby examples/exhaustive.rb` from this repository. For
five balances of zero to two cents, it checks all 1,215 positive requests
across the 243 ordered balance vectors. The original rule violates at least
one property on 186 inputs. The bounded rule passes all 1,215.

### Bounds and results

- Supply domains as keyword arguments in traversal order. Each domain is an
  array, a plain finite integer range or an enumerator. SpecHike rejects
  range subclasses and reads the original endpoints and exclusion flag
  of ordinary ranges. A proc receives all earlier
  inputs as keywords and returns a domain. Empty branches are skipped. Repeated
  values count as separate cases. A mismatch between the expected and
  visited counts at any depth aborts the check.
- Input values can be strings, symbols, integers, floats, booleans, `nil` or
  nested arrays and plain hashes of those values. Strings, containers and
  hash default values are copied and frozen. Hash subclasses, default procs
  and identity comparison are unsupported. Static enumerators are read once.
  Use deterministic inputs and isolate writes and external effects between cases.
- Return the same nonempty hash of boolean or guarded checks on every call.
  String and symbol names normalize to strings. Invalid verdicts raise
  `ArgumentError`. Exceptions from the tested code propagate.
- `limit:` defaults to 10,000. It caps the number of combinations at each
  depth, including partial inputs used to generate later domains. For example,
  two domains of size 100 reach 100 partial inputs and 10,000 complete cases.
  A run with no complete cases or a limit overrun raises `SpecHike::Error`.
  Earlier calls may already have run. The limit cannot interrupt a blocking
  generator or application call.
- `checked` counts complete cases. `failed_cases` counts each failing case once.
  `violations` maps each failed invariant to its count. `counterexamples`
  holds the first failing keyword arguments per invariant in traversal order.
  Pass them to the same operation with `**inputs` to reproduce a failure.
  Diagnostics omit large inputs by node count and scalar byte size. The full
  input stays available in `counterexamples`.
- Inspect `invariant_covered?(:Name)` and `uncovered_invariants`.
  If a rule never applies, `uncovered?` is true and `verify!` raises
  `SpecHike::MissingCoverage`. Any violation takes precedence and raises
  `SpecHike::Violation`. Both expose `error.result`. The RSpec matchers
  [`pass_verification` and `violate_invariant`](spec/exhaustive_spec.rb) also
  work with these results.

A passing run covers the supplied inputs and checks. It makes no claim about
larger inputs, other initial states or different scheduling orders.

### Declare domains and invariants

```ruby
require "spechike"

result = SpecHike.verify("allocation") do
  domain :stock, 0..4
  domain :requested, 0..6
  observe { |stock:, requested:| [stock, requested].min }
  invariant(:WithinStock) { |stock:, actual:, **| actual <= stock }
  invariant :Fulfilled, when: ->(stock:, requested:, **) { requested <= stock } do |actual:, requested:, **|
    actual == requested
  end
end
result.verify!
```

This builds the same finite check as `exhaustive`. An optional `observe`
runs once per case and shares `actual:` with all guards and rules. Use
`domain(:requested) { |stock:| 1..stock }` for dependent inputs.
`actual` and `limit` are reserved domain names. To keep the surrounding
Ruby receiver for helpers, accept an explicit builder with
`do |plan|` and call `plan.domain`, `plan.observe` and `plan.invariant`.

### Explore a finite state machine in Ruby

Two buyers can each order once. What sequence can make stock negative?
Supply an initial state, named safety properties and a block that emits
every enabled transition from the state it receives.

```ruby
require "spechike"

result = SpecHike.explore(
  initial: { stock: 1, orders: [] },
  invariants: { Nonnegative: ->(stock:, **) { stock >= 0 } }
) do |step, stock:, orders:|
  ([1, 2] - orders).each do |id|
    step.call(:Buy, { stock: stock - 1, orders: (orders + [id]).sort }, i: id)
  end
end

puts result.violation_message  # Nonnegative violated (Buy -> Buy)
p result.steps.map(&:context)  # [{"i"=>1}, {"i"=>2}]
scenario = result.scenario(:stock)
```

Add `next if stock.zero?` at the top of the block to disable purchases when
stock runs out. The [runnable example](examples/stock.rb) then exhausts
three states. Run `ruby examples/stock.rb` without Java. The
[RSpec example](spec/explorer_spec.rb) drives a separate implementation
from the generated scenario, including the buyer ID for each action.

- Each `step.call` supplies an action name, a complete successor hash and
  optional context keywords for replay. Emit no steps for a terminal state.
  Use `step` synchronously during the current block invocation.
- States must have the same nonempty set of fields. Invariants and the block
  receive them as keywords. Each predicate must return `true` or `false`.
  Use plain hashes with string or symbol keys and nil defaults. Values can be
  strings, integers, finite floats, booleans, `nil`, arrays and nested hashes.
  Snapshots are copied and frozen. Nested and result keys are strings.
- The search checks the initial state, then visits new states breadth first.
  The first violation returns a shortest path by number of actions. Transition
  order and invariant declaration order break ties. An initial violation has
  zero steps. A passing run visits every reachable state. By default it
  retains no trace.
- State identity uses Ruby hash equality for keys in the visited set.
  Normalize unordered collections, as the example sorts the order IDs.
  Include every fact that affects future actions or checks in the state.
  Context alone never distinguishes two states. Keep callbacks deterministic
  and free of external effects.
- `max_states:` defaults to 10,000 distinct states including the initial state.
  `max_transitions:` defaults to 100,000 emitted steps including repeats and
  self-loops. Exceeding either limit raises `SpecHike::Error`. Handle search
  errors around `SpecHike.explore`. Errors during `step.call` abort the search
  even if the transition block rescues exceptions. These limits cannot
  interrupt a callback that never returns or emits a step.

This checks safety properties of the supplied model. It does not check
liveness, detect deadlocks or establish that a separate application implements
every transition. Use [scenario replay](#stateful-replay) to check a concrete
execution against the model.

### Require a state to be reachable

A stock guard can appear safe when there is only one buyer. To exercise
the guard, require a state where stock has run out and another buyer can
still try to order.

```ruby
require "spechike"

buyers = [1, 2]
result = SpecHike.explore(
  initial: { stock: 1, orders: [] },
  invariants: { Nonnegative: ->(stock:, **) { stock >= 0 } },
  cover: { AnotherBuyer: ->(stock:, orders:) { stock.zero? && (buyers - orders).any? } }
) do |step, stock:, orders:|
  next if stock.zero?

  (buyers - orders).each do |id|
    step.call(:Buy, { stock: stock - 1, orders: (orders + [id]).sort }, i: id)
  end
end

result.verify!
goal = result.coverage.fetch("AnotherBuyer")
p goal.count             # 2
p goal.steps.map(&:name) # ["Buy"]
```

Change `buyers` to `[1]`. Even if you remove the guard, a single buyer
cannot oversell. The invariant still holds, but no state reaches
`AnotherBuyer`. The result is `:uncovered` and `verify!` raises
`SpecHike::MissingCoverage` naming the unmet goal.

| Result | Meaning | `verify!` |
| --- | --- | --- |
| `passed?` | All invariants hold and every required goal was reached | Returns the result |
| `uncovered?` | All invariants hold and at least one goal was missed | Raises `SpecHike::MissingCoverage` |
| `violated?` | An invariant failed before the search completed | Raises `SpecHike::Violation` |

In [RSpec](spec/coverage_spec.rb), load `spechike/rspec` and use
`expect(result).to pass_verification` for all checks. To check one goal
independently, use `expect(result).to cover_state(:AnotherBuyer)` or
`result.covered?(:AnotherBuyer)`.

- Pass `cover:` to `SpecHike.explore` as a nonempty hash of string or symbol
  names and predicates. Each goal must return a boolean. After exploration,
  SpecHike evaluates each goal once per distinct state, including the
  initial state. Repeated transitions and self-loops do not inflate counts.
- `result.coverage` uses string keys. Each goal records a matching state
  count, the first matching state and a shortest path to it. An initial
  match has an empty path. An unreached goal has count zero and `nil` for
  both `state` and `steps`. This works without `graph: true`.
- Safety violations take precedence. A counterexample stops the search
  and has no coverage report. Asking about an undeclared goal raises an
  error, including in a negated expectation. Exceeding a search limit
  still raises `SpecHike::Error` without returning a partial result.

A witness demonstrates one path within the chosen bounds. Other paths
may never reach the same state.

### Require a transition

Pass `cover_transitions: { Sale: ->(edge) { edge.name == "Buy" && edge.after["stock"].zero? } }`
to `explore`. Each predicate receives a `SpecHike::Step` with `before`,
`name`, `context` and `after`. Those four fields identify a distinct edge.
Self-loops and returns count. Repeated emissions of the same edge count
once for coverage and still consume the transition budget.

Use `result.transition_covered?(:Sale)` or inspect
`result.transition_coverage.fetch("Sale")`. Its `steps` include the matching
edge, and `state` is the destination. As with state coverage, a missing
goal fails verification. Tracking these goals retains the edges during
exploration even when graph capture is off.

### Explore a TLA+ model

With Java 21 installed, run these commands from a checkout of this repository.

```sh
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

Use `result.replay` to iterate over raw steps or [stateful replay](#stateful-replay) to run Ruby handlers and check their results. A counterexample is input for a test. Do not evaluate action names as Ruby or trigger real external effects.

### Compare reachable state graphs

Two models can visit the same states and still disagree on where an action
leads. Pass `graph: true` to `SpecHike.explore` or `SpecHike.check` to retain
every reachable transition. Run this example from the repository root with
a JDK 21 and the TLC JAR installed by `bundle exec spechike install`.

```ruby
require "spechike/rspec"
require_relative "examples/stock"

RSpec.describe "Guarded reservations" do
  it "agrees with the TLA+ model on every transition" do
    ruby = Stock.check(guard: true, graph: true)
    tlc = SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg", graph: true)
    expect(ruby.graph).to match_state_graph(tlc.graph)
  end
end
```

Both graphs contain three states and five transitions. Each buyer can buy
the last unit, and each state has an explicit `Idle` self-loop. The matcher
reports missing and unexpected entries with an example. For a changed
destination it shows the action, parameters, source and both targets.

* Compare graphs directly with `==` in Ruby. Each graph exposes frozen sets
  of `initial_states`, `states` and `transitions`. A transition is a
  `SpecHike::Step` with `before`, `name`, `context` and `after`. Discovery
  order and identical repeats do not affect equality.
* Match names, context keys and values exactly. TLC uses its JSON
  representation, including arrays for sets and sequences. Array order
  matters. SpecHike validates the state count using TLC fingerprints. If
  distinct states have the same JSON representation, graph capture raises
  an error to prevent a false match. Use compatible representations on
  both sides. Equality covers these observable values within the selected
  finite models and bounds.
* TLC graph capture rejects `VIEW` and `SYMMETRY` because they can merge
  distinct states. Remove those options before comparing full graphs.
  State constraints still apply. If they exclude every initial state, the
  completed graph is empty. Check `graph.initial_states` when a test
  requires at least one reachable state.
* Capture costs memory for the graph. TLC also uses a temporary file and
  launches the bundled Java source with the JDK. Comparing two Ruby models
  works without Java. Prefer small bounds for regression tests.
* `result.graph` raises `SpecHike::Error` when capture was disabled or a
  violation stopped the search early. Use `result.steps` for the
  counterexample. The graph is excluded from `result.to_h` and CLI output.
* Successful captures return a subclass of `SpecHike::Result` that includes
  the graph in equality and hashing. Ruby's `Marshal` preserves immutable
  graphs on their own or inside results. Results without a graph retain
  the same serialization format as 0.6.0.

## Check a Ruby implementation against a graph

The [stock example](examples/verification.rb) compares Ruby and TLC graphs,
then calls `report.conform("shop", tlc.graph) { Shop.new }`. For a standalone
check, use `SpecHike.conform(graph) { |initial| build_shop(initial) }.verify!`.

Provide a fresh isolated instance for each run. It implements three methods.

* `snapshot` returns the complete modeled state as a hash.
* `enabled_actions` returns an array of `[name, context_hash]` pairs.
  SpecHike compares these as a set, detecting missing and extra choices.
* `apply(name, context)` performs one action. Names and context keys are strings.

Each initial state is checked. For each distinct edge, SpecHike replays a
shortest route to its source and takes the edge, comparing state and enabled
actions at each step. A mismatch returns `initial`, `steps`, `expected` and
`actual`. Calling `verify!` raises `SpecHike::ConformanceMismatch`.
The graph must be reachable and deterministic for each state, name and
context. The default `max_steps: 100_000` caps total action calls including
prefixes before any factory runs.

This checks the adapter's observations on those routes. Hidden history,
concurrent schedules, unreported actions and liveness remain outside the
guarantee. Include all information affecting future behavior in the model.

## Prove an integer function

Install Lean 4.37.1 on your PATH or use Elan with
`elan toolchain install leanprover/lean4:v4.37.1`. No extra gem is needed.

```ruby
require "spechike/lean"

remaining = SpecHike::Lean.function(:stock, :demand, body: "demand > stock ? 0 : stock - demand")
p remaining.call(5, 2) # 3
proof = remaining.prove("result >= 0").verify!
puts proof.source
remaining.prove("result == stock - demand", given: "stock >= demand && demand >= 0",
                witness: [2, 1]).verify!
```

The built-in Ruby parser produces a typed term with an evaluator, a Lean
expression and safety conditions. Parameters default to `Integer`. Use
`types: { active: :boolean, lines: [Integer] }` to declare Booleans and
arrays of integers. A claim must mention `result`. Supply a satisfying
`witness:` in parameter order for every `given:` guard. The theorem checks
the witness and the guarded conclusion.

| Ruby subset | Meaning in the theorem |
| --- | --- |
| Decimal integers, unary minus, `+`, `-`, `*`, `abs`, `[a, b].min` and `.max` | Mathematical integers, suitable for amounts in cents |
| Integer `/` and `%` | Floor division and remainder with Ruby signs. Each executed divisor must be nonzero |
| Comparisons, `true`, `false`, `!`, `&&`, `\|\|`, ternary and two-branch `if` | Strict Boolean tests, short-circuit and branch-specific obligations |
| Integer arrays, `sum`, `length`, `size`, `map`, `select`, `count` | Finite lists of arbitrary length, including empty lists and duplicates. Blocks take one fresh variable and contain one expression |

For example, `cents / 2` satisfies `result * 2 + cents % 2 == cents`.
Dropping the remainder loses a cent on odd amounts. Division inside the
guard must be safe before assuming the guard. Division in a map must be
safe for each executed element. Floats, decimal rounding policies and
partial operations such as the minimum of a possibly empty list are outside
the subset.

### Prove a Ruby method

Save the following in a Ruby file and run it with Ruby.

```ruby
require "spechike/lean"

class Invoice
  def self.total(lines)
    lines.map { |cents| cents * 2 }.sum
  end
end

total = SpecHike::Lean.from_method(Invoice.method(:total), lines: [Integer])
total.prove("result == lines.sum * 2").verify!
```

On MRI, pass a bound public `Method` from a UTF-8 file. For an instance
method use `SpecHike::Lean.from_method(Inventory, :remaining, stock: Integer,
demand: Integer)`. This keeps the lookup class available for checking
inherited methods. A bare `UnboundMethod` loses that information and is rejected.
Declare every required positional and keyword parameter. `call` takes
values in signature order and evaluates the translation. A method may
assign fresh locals once and finish with a supported expression.
SpecHike recompiles the file and compares the method's instruction sequence
to the loaded definition. It checks again after Lean finishes. Unsupported
syntax, state access, helpers, aliases, dynamic definitions and stale
source raise errors.

For RSpec, `extend SpecHike::Examples` after requiring `spechike/rspec`.

```ruby
RSpec.describe Inventory do
  extend SpecHike::Examples

  prove :remaining, stock: Integer, demand: Integer do |stock, demand|
    expect(subject.remaining(stock, demand)).to be >= 0
  end
end
```

The [proof block](spec/prove_spec.rb) is parsed as a declaration. Use
one positional call with matching names and order, then `eq` or a `be`
comparison. Zero-argument calls accept either `subject.answer` or
`subject.answer()`. The matcher can use signed integers and Booleans. `subject` identifies the described instance method.
Use `on: :class` and `described_class` for class methods. Use
`claim: "result >= 0"` instead of a block for keyword methods.
The proof does not instantiate the subject or model RSpec hooks and mocks.

Use `types:` for method parameters sharing names with proof options.
For example, `prove :cap, types: { claim: Integer, limit: Integer },
claim: "result <= limit", lean: "lean", timeout: 20` declares two inputs
and configures the prover separately. Shorthand types can be mixed with
`types:` as long as each input is declared once.

### Trust and limitations

Only `:proved` passes. Lean checks the generated theorem with simplification,
`omega`, `grind` and list induction. SpecHike checks the reported axioms
against `propext`, `Classical.choice` and `Quot.sound`. An `:unproved` goal
fails `verify!` with `SpecHike::ProofFailure`. A failed tactic alone does
not establish a counterexample. Identical operands in reflexive comparisons
produce a warning. This catches only simple tautologies.

Use a trusted Lean executable on a POSIX host. `lean:` selects the binary.
`timeout:` changes the ten-second deadline for its process group. SpecHike
also limits CPU time, output to 1 MiB and Linux address space to 8 GiB.
Missing tools, timeouts and unexpected diagnostics raise errors.

#### Trusted computing base

Lean proves the generated theorem for the declared types and guard.
Applying that result to Ruby requires several assumptions.

- MRI loads the inspected source, reflection reports the active definition
  and the code stays stable during verification. SpecHike compares compiled
  instructions at translation and rechecks method identity and the file
  digest on subsequent calls.
- SpecHike translates the supported Ruby subset faithfully. Its evaluator
  and contract checker rely on standard Ruby semantics. Checks for replaced
  operations include `Proc#call` and `Hash#values_at`. Arbitrary monkey
  patches, concurrent changes and untrusted code in the process are outside
  the guarantee.
- Use a trusted Lean installation and kernel. Review the exported theorem
  and assumptions when relying on a proof. The translator and the Ruby
  runtime remain outside the kernel's verification.

Keep the process free of refinements and instrumentation that changes
semantics. The file-wide refinement scan rejects `using` identifiers and
string tokens, and `send` or `__send__` without a literal symbol target.
It can reject unrelated code and cannot detect every dynamic activation.

Finite checks rely on deterministic generators and callbacks. They cover
the inputs visited, the model states reached and the observations exposed
by the adapter. A replay also relies on a faithful projection of application
state. A proof of a pure calculation leaves the surrounding Rails workflow,
external effects and resource exhaustion outside its scope.

#### Running proofs in a separate process

For pure code that can load independently of Rails, run a standalone
verification file before booting the application. From this checkout with
Lean on `PATH`, the following command writes three refund proofs and a JSON
report.

```sh
mkdir -p tmp/verification
env -u RUBYOPT -u RUBYLIB ruby --disable-gems -Ilib examples/refunds.rb tmp/verification
```

This starts a fresh interpreter without RubyGems or Ruby preload settings.
It still trusts the executable, environment and files it loads. Keep
application replay in the application process when the adapter depends on
Rails. The standalone run cannot attest to patches or state in that process.

### Track one property across engines

```ruby
require "spechike/lean"

balance = SpecHike::Lean.function(:paid, :refunded, body: "paid - refunded")
report = SpecHike::Report.new
row = report.property(:Conservation, balance, "result + refunded == paid",
                      domains: { paid: 0..5, refunded: 0..5 })
row.verify!
p report.to_h[:checks]["Conservation"][:evidence]
```

For a zero-argument method, pass `domains: {}` to `report.property`.
The exhaustive check runs once with the empty argument list. A false
claim records `{}` as its counterexample. A guard that never applies
still fails coverage. Other functions require their declared inputs.

The [refund example](examples/refunds.rb) adds `model:` and `implementation:`.
Each projected state supplies all input symbols and `:result`. Each must
meet the guard, match the translated output and satisfy the same claim.
Finite input checks skip out-of-guard inputs and require at least one
applicable case. Conformance replays the captured graph only after the
model passes. A failed model leaves requested conformance `blocked`.
Omitted checks are `not_requested`. Use `lean: nil` explicitly for finite
checks without a proof. Every requested check must pass for the row to pass.

Run `mkdir -p verification && bundle exec ruby examples/refunds.rb verification`
to export three Lean files and a JSON report. Recheck a theorem with
`lean verification/RefundConservation.lean`. Each row links to its own
finite counts, proof and model or implementation checks when requested.

## Verification reports

```ruby
require "spechike"

report = SpecHike::Report.new(bounds: { stock: 5 }, assumptions: ["Sequential orders"])
begin
  report.exhaustive("capacity", stock: 0..5) { |stock:| { Nonnegative: stock >= 0 } }
  report.verify!
ensure
  report.write("verification.json")
end
```

Use unique check names with `exhaustive`, `explore`, `check`, `compare`,
`conform`, `replay` and optionally `prove`, or pass `report:` to
`SpecHike.verify`. Empty reports, errors and incomplete checks fail.
Invalid or duplicate names fail the report and appear in `rejected`, preserving earlier results.
Completion and success are separate. For example, a complete search can
miss a required goal. Bounds and assumptions are caller-supplied metadata.
Reports include names, counts and statuses. Proofs also record parameter
and result types, claim and guard text, safety obligation counts, warnings,
Lean version and theorem digest. Method proofs include the owner, name
and source digest. Keep this metadata safe to publish. Case inputs,
state payloads and generated proof text stay out of JSON. Exported Lean
files contain witness literals.

## Trace fixtures

Use a small JSON fixture to check the same behavior in a model and in a Ruby
test. Each event has a string `action` and the fields you chose to observe
**after** that action. From the repository root, capture a counterexample once.

```ruby
require "spechike"

result = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg")
abort "Unexpected result" unless result.invariant == "Nonnegative"

events = result.trace(:stock, &:name)
SpecHike::Trace.write("oversell.json", events)
```

This example ignores buyer identity because either buyer can order first.
The resulting [fixture](examples/oversell.json) records two purchases with
stock falling to zero and then to minus one. Review changes to the fixture
like test expectations. `Trace.write` replaces the given file, so keep it
outside the test run.

* `result.trace(:stock)` keeps each action name, its nonempty `context` and
  the selected post-state values. Missing fields raise `SpecHike::Error`.
  The keys `action` and `context` are reserved.
* A block replaces the action name and context with one label. For example,
  `result.trace(:stock) { |s| "#{s.name}(#{s.context.fetch("i")})" }` records
  the buyer ID in the action. Use `&:name` to drop all parameters.
* `result.trace(:stock, sets: [:orders])` also includes `orders`, sorted on a
  copy. Use this for sets of comparable values such as integer IDs. Ordinary
  arrays keep their order. Use the same ordering in your Ruby observations.
* An initial violation has no events. Check `result.states.first` for its
  initial state. Asking for a trace of a passing result raises `SpecHike::Error`.

## Scenario fixtures

Use a scenario when the initial state matters. It stores the name of the
violated invariant, the initial observations and the ordered events in a
single [JSON fixture](examples/oversell-scenario.json). Select at least one
field. The same projection and set ordering apply before and after actions.

Capture a fixture once with TLC and review it before using it in tests.
`write` replaces the file at the given path.

```ruby
require "spechike"

result = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg")
scenario = result.scenario(:stock, &:name)
scenario.write("oversell-scenario.json")
```

Replay the checked-in fixture without Java. Pass the scenario object or its
path to `SpecHike.replay`. Omit `initial` if the test already has its data.

```ruby
require "spechike"

scenario = SpecHike::Scenario.load("examples/oversell-scenario.json")
abort "Unexpected invariant" unless scenario.invariant == "Nonnegative"

stock = nil
SpecHike.replay(scenario) do |r|
  r.initial { |state| stock = state.fetch("stock") }
  r.action(:Buy) { stock -= 1 }
  r.observe(:stock) { stock }
end
```

Replay validates all events and registrations before calling the setup
block with a mutable copy of `scenario.initial`. It reads every observer
before the first action, even when setup is omitted. A mismatch raises
`SpecHike::StateMismatch` with step `0` and action `nil`. No action runs in
that case. When TLC finds an initial violation, this check still runs and
successful replay returns an empty event array.

The scenario's values are frozen. Use `scenario.events` with `match_trace`
to compare only the post-states and actions, or compare complete scenarios
with `eq`. Replay checks the selected observations along one path. A match
can reproduce a defect. The invariant name identifies the model failure
and is never evaluated as Ruby.

## Stateful replay

When each model action corresponds to one Ruby operation, use
`SpecHike.replay`. Give it a fixture path or an array from `result.trace`.
Register handlers for the actions and observers for the post-state fields.
This example runs without Java from the repository root.

```ruby
require "spechike"

stock = 1
events = SpecHike.replay("examples/oversell.json") do |replay|
  replay.action(:Buy) { stock -= 1 }
  replay.observe(:stock) { stock }
end

p events.map { |event| event.fetch("stock") } # [0, -1]
```

Replay invokes the registered handler once per step, reads the observers and
compares their values with that step. It returns the observed events on success.
If the handler stops selling at zero, the second purchase raises
`SpecHike::StateMismatch` with `step 2 Buy stock expected -1, got 0`. The error
exposes `step` (one-based), `action`, `field`, `expected` and `actual`.
No later action runs. Changes already made stay in place, so use isolated
test data and stub external services.

### Keeping parameters

The [stock example](examples/stateful_replay.rb) passes each action's
`context` as keyword arguments. Nested keys remain strings. The handler
receives a copy, so modifying its arguments leaves the fixture intact.

```ruby
require "spechike"

result = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg")
orders = []
SpecHike.replay(result.trace(:stock, sets: [:orders])) do |replay|
  replay.action(:Buy) { |i:| orders << i }
  replay.observe(:stock) { 1 - orders.size }
  replay.observe(:orders, set: true) { orders }
end
```

Before invoking any handler, replay checks every event for a matching action,
compatible keywords and exactly the observed fields. Register at least one
observer. A plain trace needs at least one event. Use a
[scenario](#scenario-fixtures) for an initial violation or to register
setup with `initial`. Labels such as `Buy(1)` are literal
action names. Keep the default context when you want a single parameterized
handler.

### Recording callbacks

When one operation emits several events, use `SpecHike::Recorder` to observe
the actual order. Call `record` at each callback. It reads every observer
and snapshots the result immediately.

```ruby
require "spechike"

reserved = []
trace = SpecHike::Recorder.new do |recorder|
  recorder.observe(:reserved, set: true) { reserved }
end

reserved << 2
trace.record("Reserve", context: { i: 2 })
reserved.clear
trace.record("Release", context: { i: 2 })
p trace.events.map { |event| event.fetch("reserved") } # [[2], []]
```

In RSpec, compare `trace.events` with `match_trace(expected)` after the
operation returns. A recorder collects events without driving the application.
Use a fresh recorder per test. Both APIs are synchronous.

## Minitest

Require `spechike/minitest` and include `SpecHike::Assertions` in a test class.
Use `assert_verification result`, `assert_invariant_violated result, :Name`,
`assert_invariant_covered result, :Name`, `assert_state_covered result, :Name`,
`assert_transition_covered result, :Name` or `assert_state_graph expected, actual`.

## Rails and RSpec

In an RSpec project, add `gem "spechike", group: :test, require: false` to
the Gemfile and run `bundle install`. Load the matchers explicitly with
`require "spechike/rspec"`. The core gem has no RSpec dependency.

Extend a group with `SpecHike::Examples` to turn each declarative
[`verify` block](spec/verification_spec.rb) into a passing-or-failing example.
Use the explicit `do |plan|` form for access to `let`, `subject` and
example helpers. Use `cover_invariant(:Fulfilled)` or `cover_transition(:Sale)` to check
individual goals alongside `pass_verification`.

The [stock specs](spec/stock_spec.rb) use the same fixture in two tests.
The TLC comparison needs Java and `bundle exec spechike install`.

```ruby
require "spechike/rspec"

RSpec.describe "Stock model" do
  it "checks both configurations" do
    expected = SpecHike::Trace.load("examples/oversell.json")
    guarded = SpecHike.check("examples/Stock.tla", config: "examples/safe.cfg")
    expect(guarded).to pass_verification

    unguarded = SpecHike.check("examples/Stock.tla", config: "examples/unsafe.cfg")
    expect(unguarded).to violate_invariant("Nonnegative")
    expect(unguarded.trace(:stock, &:name)).to match_trace(expected)
  end
end
```

A separate Ruby test can run with just the JSON fixture. In Rails, pass a
`Rails.root.join(...)` path to `Trace.load` and record values from the
application at each step. No JVM or network access is needed here.

```ruby
require "spechike/rspec"

RSpec.describe "Stock observations" do
  it "reproduces the oversell" do
    stock = 1
    events = 2.times.map do
      stock -= 1
      SpecHike::Trace.event("Buy", stock: stock)
    end

    expect(events).to match_trace(SpecHike::Trace.load("examples/oversell.json"))
  end
end
```

`Trace.event` copies JSON values at observation time and converts symbol
keys to strings. `match_trace` compares arrays in order, including their
length, keys and values. It reports the first difference, for example
`step 2 Buy stock expected -1, got 0`. Map application IDs to model IDs
explicitly and choose which fields to check. A fixture only covers those
observations along one path.

## TLC results

| Outcome | Ruby | CLI |
| --- | --- | --- |
| Search completed without a reported error | `result.passed?` | JSON, exit 0 |
| Invariant violated | `result.violated?` | JSON, exit 1 |
| Invalid input, deadlock, unsupported outcome or execution failure | `SpecHike::Error` | stderr, exit 2 |

TLC explores the model under the bounds and assumptions in your configuration. Call `result.verify!` to raise `SpecHike::Violation` on a counterexample and inspect `error.result` for the trace. A passing check cannot prove an arbitrary Ruby implementation correct. The [replay example](examples/replay.rb) compares a separate Ruby implementation to the trace.

The [refund example](examples/Refund.tla) checks five ordered balances of zero to two cents and all legal requests, including zero. The extra 243 zero requests bring the total to 1,458 inputs. The [original rule](examples/original.cfg) can round two half-cent shares up and allocate two cents for a one-cent request. The [bounded rule](examples/bounded.cfg) reserves enough capacity for later shares and passes all 8,748 reachable states. Both models start with known balances.

## TLC runtime

* Run only trusted models. The temporary directory isolates output but does not sandbox specifications. Each run copies sibling `.tla` files and the selected config.
* The explicit install command downloads [TLC 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0). SpecHike checks its SHA-256 before installation and every run. Upstream has replaced this release asset. Only the pinned builds from [8650790](https://github.com/tlaplus/tlaplus/commit/865079098ff49444e6e0b814adf9f88699db9d61), [7c00e6c](https://github.com/tlaplus/tlaplus/commit/7c00e6c4f31e587b17fdd8a9a619ddd150d2bd6e) and [52a6ba2](https://github.com/tlaplus/tlaplus/commit/52a6ba2d8259ab43c365cc525d4f36e4da2986c9) are accepted. Reports include `tlc_sha256` to distinguish them. The JAR is cached under `$XDG_CACHE_HOME/spechike` or `~/.cache/spechike`. Set `TLC_JAR` for an offline copy and `TLC_JAVA` for an absolute Java executable path.
* Each call to `SpecHike.check` starts one JVM with a 512 MiB heap and one TLC worker. The default 30-second deadline kills the JVM and raises `SpecHike::TimeoutError`. Pass `timeout: 120` for a longer check. Use a test or CI job outside the web request path.
* Requiring the gem does not start Java or access the network. TLC is distributed separately.

## Development

```sh
bundle install
bundle exec spechike install
COVERAGE=1 bundle exec rake test
bundle exec rspec
bash script/check-package
```

CI tests Ruby 3.2 through 4.0 on Linux and Ruby 3.4 on macOS. SimpleCov requires at least 95% line coverage and 90% branch coverage on Ruby 3.4. Download the HTML report from the coverage artifact. The package job installs the built gem into a clean directory and checks all three exit codes.

To run the additional Lean tests, set `SPECHIKE_TEST_LEAN=1` before running
`bundle exec rake test`. Linux Ruby 3.4 CI requires them. Its `verification`
artifact includes a JSON report and two proof files. To reproduce it locally
with JDK 21, TLC and Lean installed, run

```sh
mkdir -p verification
bundle exec ruby examples/verification.rb verification/report.json verification
lean verification/Nonnegative.lean
lean verification/Exact.lean
```

Omit the final directory argument to run the stock example without Lean.

## Releases

[Run the release workflow](https://github.com/momiji-rs/spechike/actions/workflows/release.yml) manually on `main` to test the RubyGems OIDC exchange without publishing. The workflow runs CI, verifies the package and requests a short-lived credential in the `release` environment. No stored RubyGems API key is needed.

To publish, merge the version bump and changelog into `main`, then push a matching `vMAJOR.MINOR.PATCH` tag. The release workflow checks that the tagged commit belongs to `main` and that the version matches. It pushes the exact gem tested by CI.

## License

[MIT](LICENSE)
