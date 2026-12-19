# Changelog

## 0.2.0

* Compare model runs and Ruby observations with the optional RSpec matchers in `spechike/rspec`.
* Project selected post-state fields with `Result#trace`, keeping action parameters by default and sorting explicitly declared sets.
* Record events and read or write JSON trace fixtures with `SpecHike::Trace`. Fixture comparisons run without Java.

## 0.1.0

* Run TLA+ safety models from Ruby or the `spechike` command.
* Return structured states and actions for replay, including initial violations.
* Verify the TLC 1.8.0 JAR with SHA-256 and isolate each JVM run.
* Include stock and proportional refund examples.
