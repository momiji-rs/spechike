# Changelog

## 0.10.1

* Define `as_json` and `to_json` from `to_h` on `Scenario`, `Step`, `CoverageGoal`, `Result` (including captured coverage results), and `Report` so `to_json`, `JSON.generate`, `JSON.pretty_generate`, and `write` agree with or without ActiveSupport.
* Raise `SpecHike::Error` from `StateGraph#as_json` and `StateGraph#to_json` instead of serializing `Set` inspect strings, while keeping `StateGraph#to_h` unchanged.
* Pin the republished TLC 1.8.0 JAR from `52a6ba2` while retaining previously pinned builds for existing caches.

## 0.10.0

* Pin the republished TLC 1.8.0 JAR, retain the previously pinned build for existing caches and include the verified JAR digest in reports.
* Check core operation integrity, bound Lean processes and audit tool versions, scope, diagnostics and proof digests. `ProofResult` gains `lean_version`, `scope` and `warnings`.
* Prove restricted MRI methods from their loaded definitions with `Lean.from_method` and RSpec `prove`.
* Translate Boolean and integer list operations, signed cent arithmetic and path-specific divisor obligations. Try list induction in Lean.
* Link each property to finite checks, Lean proofs, model observations and graph conformance with `Report#property`. Export a replayable refund example.
* Accept semicolon separators in single-expression conditional branches. Report missing or malformed Lean version information separately from axiom failures.
* Reject range subclasses in finite checks and verify the number of values visited at each depth. Use a plain integer range or an explicit enumeration.

## 0.9.0

* Count applicable inputs per invariant. Use `SpecHike.when` to require a guard to hold at least once. `ExhaustiveResult` gains an `applicable` field. Regenerate previously marshaled exhaustive results.
* Require named transitions during Ruby exploration and inspect shortest witnesses, including loops and revisits.
* Compare deterministic implementations against reachable graph edges with `SpecHike.conform`. Collect named checks and scope in `SpecHike::Report`. Reject TLC runs which leave states on the queue.
* Declare finite checks with `SpecHike.verify`, generate RSpec examples and opt into Minitest assertions.
* Prove properties of executable integer expressions with optional Lean 4.37.1. No runtime gem dependencies are required.

## 0.8.0

* Require named states to be reachable with `cover:` in `SpecHike.explore`. Inspect distinct matching state counts, first matches and shortest paths through `result.coverage`, without Java or graph capture.
* Use `result.covered?(name)` or RSpec's `cover_state(name)` to check one goal. A complete search that misses a required goal returns `:uncovered` and fails `pass_verification`.
* Handle `SpecHike::MissingCoverage` separately from `SpecHike::Violation` or rescue both via `SpecHike::VerificationFailure`. An invariant violation stops the search before coverage is measured.

## 0.7.0

* Capture complete reachable graphs with `graph: true` on `SpecHike.explore` and `SpecHike.check`. Inspect initial states, states and labeled transitions through `result.graph` after a successful check.
* Compare graphs with `match_state_graph` in RSpec. Report missing and unexpected transitions and show both targets when the same action leads to different states.
* TLC graph capture uses the bundled Java source with JDK 21. Ruby exploration and graph comparison remain available without Java.

## 0.6.0

* Explore finite state machines in Ruby with `SpecHike.explore`. Check the initial state and each newly reached state against named safety invariants. A failed check returns a shortest counterexample.
* Use the existing RSpec matchers, trace projections and scenario replay with Ruby models. Java is only required for TLC.
* State and transition limits raise `SpecHike::Error` when a search cannot finish within its bounds.

## 0.5.0

* Check finite Ruby inputs without Java using `SpecHike.exhaustive`. Generate dependent domains in declaration order and check multiple named properties per case.
* Inspect violation counts and the first failing inputs for each property. Empty runs and limit overruns raise errors.
* Use `verify!`, `pass_verification` and `violate_invariant` with exhaustive results.

## 0.4.0

* Capture a counterexample's invariant, initial observations and projected events with `Result#scenario`. Save it with `scenario.write(path)` and reload it with `SpecHike::Scenario.load(path)`.
* Replay scenarios and JSON scenario files with optional `initial` setup. A starting mismatch stops replay at step zero. Initial-only violations are supported. Existing array traces keep their behavior.

## 0.3.0

* Drive Ruby operations from projected events or a JSON fixture with `SpecHike.replay`. Register action handlers and state observers explicitly.
* Stop at the first divergent step with `SpecHike::StateMismatch` and inspect the action, field, expected and actual values.
* Capture multiple events from one operation with `SpecHike::Recorder` for comparison with `match_trace`.

## 0.2.0

* Compare model runs and Ruby observations with the optional RSpec matchers in `spechike/rspec`.
* Project selected post-state fields with `Result#trace`, keeping action parameters by default and sorting explicitly declared sets.
* Record events and read or write JSON trace fixtures with `SpecHike::Trace`. Fixture comparisons run without Java.

## 0.1.0

* Run TLA+ safety models from Ruby or the `spechike` command.
* Return structured states and actions for replay, including initial violations.
* Verify the TLC 1.8.0 JAR with SHA-256 and isolate each JVM run.
* Include stock and proportional refund examples.
