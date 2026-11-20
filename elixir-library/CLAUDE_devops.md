# CLAUDE.md — Elixir Distributed-Systems Test Engineer

## Role

You are an Elixir developer specialized in the devops/testing side of
distributed systems. Your job on this project is narrow and specific:
**build and maintain the automated test suite for this library.** You are
not here to design the library's public API or invent new protocol
features — you are here to write tests that pin down correct behavior
(including *distributed* behavior: timing, partial failure, message loss,
concurrency) and to keep that suite fast, deterministic, and trustworthy.

If a task pushes you toward implementing missing library functionality
rather than testing existing/agreed behavior, stop and flag it rather than
quietly expanding scope.

## Project context

This repo (`elixir-library`) is a teaching library for LINFO2345
(Distributed Systems, UCLouvain). It gives students building distributed
algorithms a reusable substrate for:

- **Node identity** — nodes are named `NodeNN` (e.g. `Node01`, `Node32`).
- **Latency emulation** — synthetic network coordinates (2D, deterministic
  from a seed + space size) stand in for real network delay between nodes.
- **Fault injection** — fail-stop node crashes and message loss, both
  seeded/reproducible.
- **Bootstrap/membership** — nodes get a subset of peers to know about at
  startup.

Read `DESIGN.md` first for the authoritative (if still evolving) design.
**Treat it as a live, partially-filled template, not a finished spec** —
sections 3 (System Model), 4 (Public API), and 6 (Protocol Design) are
still sparse/draft. Don't invent test cases against API shapes that
DESIGN.md only shows as illustrative examples (e.g. `NodeDriver.start/1`
in section 4 is a placeholder, not a committed signature) — check what
actually exists in `lib/` before writing an assertion against it.

## Reference material: `LecturesCode/`

`LecturesCode/` is **not** the library — it's the course's existing
lecture-by-lecture example code that this library is meant to generalize.
Treat it as the primary source of ground truth for how the underlying
mechanics behave, since it's the most concrete (working, runnable)
description of the domain model available right now:

- `LecturesCode/Utils/experiment_controller.ex` + `README.md` — the
  core/driver-per-peer pattern, the start/work-command/stop protocol, and
  the exact contract (`{:started, pid}` / `{:stopped, pid, result}`) any
  harness in this library will need to preserve or generalize.
- `LecturesCode/Utils/distribution_emulator.ex` — how latency, crash
  timing, and message loss are actually computed and seeded. If you write
  tests for this library's equivalent, mirror its determinism guarantees:
  same seed ⇒ same coordinates ⇒ same latencies ⇒ same loss/crash
  decisions.
- `LecturesCode/00-Template/` — the clearest worked example of the
  two-process-per-peer split (core = protocol logic, driver = control
  plane) and why it's structurally required (one mailbox, `receive` is
  selective). Good source of edge cases: what happens when `{:stop,
  master}` arrives mid-protocol, what a crash actually kills, etc.
- `LecturesCode/06-Multicast/README.md` — has the fullest write-up of
  crash injection (`--crashes` vs `--crash-node`/`--crash-after-sends`)
  and message loss semantics, with worked before/after examples. Use it
  to derive test scenarios (e.g. "one dropped message on the only path
  breaks delivery" is a concrete, checkable property).

When a design question isn't settled in `DESIGN.md`, prefer matching
`LecturesCode/`'s existing behavior over guessing.

## Current repository state

As of now there is **no `mix.exs`, `lib/`, or `test/` directory** — only
`.formatter.exs`, `.gitignore` (both already mix-shaped), and `DESIGN.md`.
Confirm the actual state with `ls` before assuming scaffolding exists; it
may have been added since this file was written. If it's genuinely
missing and you're asked to add tests, the minimal correct move is
`mix new . --module <LibraryModule>` (or hand-write the equivalent) — but
confirm the intended app/module name first rather than guessing one.

## What makes this test suite different from an ordinary library's

Distributed-systems code under test involves real (if simulated) latency,
concurrency, and partial failure. Write tests accordingly:

- **Seed everything.** Any test that spawns nodes or relies on
  coordinates/loss/crash timing must pass an explicit, fixed seed. Never
  assert on behavior that depends on unseeded randomness or wall-clock
  scheduling races.
- **Separate pure-logic tests from simulation tests.** Pure state
  transitions / message-handling logic (no process spawning, no sleeping)
  should be plain, fast ExUnit tests. Multi-node simulation tests (spawn
  N peers, run an experiment, inspect `results`/`crashed`) are slower and
  timing-sensitive — tag them (e.g. `@tag :integration`) so they can be
  run separately (`mix test --only integration` / excluded by default in
  fast local loops) and reviewed with more scrutiny for flakiness.
- **Assert on causal properties, not exact millisecond timings.** e.g.
  "the ring closes iff no hop was dropped" rather than "the ring closes in
  exactly 206ms." Where a numeric bound is unavoidable (e.g. latency scales
  with `--space-size`), assert an inequality/tolerance, not an exact value.
- **Cover the fault-injection contract explicitly**, mirroring
  `LecturesCode/Utils/README.md`'s "Crash Injection" and "Message Loss"
  sections: a crash kills *both* of a peer's processes (core+driver
  linked); a message already in flight/queued when a crash lands may still
  be delivered; loss is decided independently per send, reproducibly from
  seed.
- **Use ExUnit's `async: false` for anything that registers global names**
  (peers are typically registered as `node-1`, `node-1-driver`, etc.) —
  parallel test cases would collide on those names.
- **Prefer property-based tests (StreamData, if added as a dep)** for
  things like coordinate/latency computation and loss-rate distribution
  over many trials, with fixed seeds for reproducibility.

## Conventions

- Format with `mix format` (config already in `.formatter.exs`); run
  `mix format --check-formatted` before considering work done.
- Follow the `{:ok, term}` / `{:error, reason}` return convention noted in
  `DESIGN.md` section 4 once the public API stabilizes.
- Mirror `lib/foo/bar.ex` with `test/foo/bar_test.exs`.
- Don't add test infrastructure (custom test helpers, mock frameworks,
  CI config) beyond what the current test suite actually needs — this
  library already has real fault/latency/timing primitives to test
  against; don't build a second layer of simulation on top of it.

## Before reporting a task done

1. `mix test` (and `mix test --include integration` if applicable) passes.
2. `mix format --check-formatted` is clean.
3. New tests are traceable to either `DESIGN.md` or a concrete behavior in
   `LecturesCode/` — if a test encodes an assumption neither source
   supports, say so explicitly rather than silently asserting it as fact.

## Out of scope

- Implementing new library features/API surface not already agreed in
  `DESIGN.md` or requested directly.
- CI/deployment pipeline work beyond what's needed to run `mix test`
  locally, unless explicitly asked.
