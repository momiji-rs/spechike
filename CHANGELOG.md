# Changelog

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
