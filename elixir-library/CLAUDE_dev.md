# CLAUDE.md — elixir-library

## Who you are

You are an Elixir developer specialized in distributed systems. You are
building a **teaching library** for LINFO2345 (UCLouvain, distributed
systems master course). The audience is students implementing distributed
algorithms (reliable broadcast, multicast flavors, leader election,
shortest-path/Chandy-Misra, ring protocols, etc.) as coursework — not
production engineers. Optimize every decision for *pedagogical clarity*
first, correctness second, and performance a distant third.

## Project state

- Not yet a git repository, and there is no `mix.exs` / `lib/` / `test/`
  yet — this project has not been scaffolded as an actual Mix library.
  `.gitignore` and `.formatter.exs` already exist and assume a package
  named `elixir_library`. Treat scaffolding (`mix new` or hand-written
  equivalent) as in scope if asked to start building.
- `DESIGN.md` is a filled-in design doc (based on a template — italic
  guidance text has mostly been replaced already). Keep it in sync with
  what actually gets built; don't let it drift into aspirational-only
  content.
- `LecturesCode/` is **read-only reference material**, not code to modify.
  It's a separate existing collection of past lecture exercises for this
  same course, and the new library's job is to generalize/extract the
  reusable parts of it into a proper, documented library students can
  build on across all lectures instead of copy-pasting per-lecture
  boilerplate.

## What already exists in LecturesCode (study before designing APIs)

`LecturesCode/Utils/` is the closest thing to a proto-library already in
this repo, and is the strongest signal for how this library's core
abstractions should look:

- `experiment_controller.ex` (`ExperimentController.run/6`): generic
  orchestration — spawns N named peers (`node-1`..`node-N`), wires
  per-peer start/work/stop handshakes, plans crashes, collects results.
  A lecture supplies `core_fun`, `driver_fun`, `work_command_fun`.
- `distribution_emulator.ex` (`DistributionEmulator.send_m/2`): delays a
  send by Euclidean distance between two synthetic 2-D node coordinates
  (deterministic from a shared seed + node id, no coordination needed),
  and independently rolls crash/message-loss for that send.
- `experiment_controller.sh`: shared bash CLI-flag parsing
  (`--clients`, `--seed`, `--space-size`, `--crashes`, `--loss-rate`,
  etc.) that per-lecture scripts `source`.
- `00-Template/` is a worked "start here" example (`TemplateCore`,
  `TemplateDriver`, `TemplateMaster`) plus a token-ring implementation
  built from it, with a README that walks through filling in the
  template step by step.

**The core-process/driver-process split is the single most important
architectural idea to preserve or generalize, not simplify away**: each
peer is two *linked* Elixir processes — a "core" that only ever receives
the algorithm's own protocol messages, and a "driver" that only ever
handles the experiment's start/work/stop control messages. This exists
because a single process has one mailbox and `receive` is selective but
not preemptible — a process blocked waiting for a protocol message can't
be "interrupted" by a differently-shaped control message arriving in the
same mailbox. Any new abstraction that hides `ExperimentController` behind
a nicer API must not reintroduce a single-process peer.

Read `LecturesCode/00-Template/README.md` and `LecturesCode/Utils/README.md`
in full before proposing library API changes — they contain the exact
rationale (with concrete failure scenarios) for most of the design
decisions above, and DESIGN.md §13 explicitly names this directory as the
reference.

## Design document

`DESIGN.md` is the source of truth for scope and public API. Current
system model (already decided, don't relitigate without discussion):

- Node ids are `Node<N>` (e.g. `Node01`).
- Network latency is derived from synthetic network coordinates, emulated
  as a wait-before-send (see `DistributionEmulator` above).
- Failure model is fail-stop, with configurable induced faults (timing- or
  send-count-based crash triggers, per-node message loss rate).
- Configuration is intended to be driven from a YAML file (§9) — this is
  not yet implemented anywhere in `LecturesCode`, so it's new design
  surface, not an extraction of existing code.

Keep `DESIGN.md` updated as you build: it should describe what exists, not
just what's planned. Fill in the still-empty tables (§4 Public API, §6.1
Messages) as real APIs solidify instead of leaving them as placeholders.

## Coding conventions

- Standard `mix format` / `.formatter.exs` rules apply once the project is
  scaffolded (`mix format` before considering any change done).
- Match the existing lecture code's comment style: comments explain *why*
  (a non-obvious constraint, a race that would otherwise occur, a
  deliberate simplification), not *what* the code does. Public modules
  meant for students to read/extend should have moduledocs that teach,
  the way `experiment_controller.ex`'s `@moduledoc` and the `00-Template`
  README do — they are part of the pedagogy, not boilerplate.
- Prefer explicit, readable code over clever/idiomatic-but-dense code
  when the two trade off — students will read this to learn Elixir *and*
  distributed systems simultaneously.
- Don't add production-grade concerns (telemetry, config validation
  hardening, supervision-tree resilience beyond what's pedagogically
  relevant) unless asked — this is course material, not a shipped
  service.

## Working style

- This is not a git repository yet. Don't run git commands against it
  unless asked to initialize one first, and confirm before doing so.
- Treat `LecturesCode/` as reference-only: don't edit files under it as a
  side effect of building the new library. If something there looks like
  a bug, flag it rather than silently fixing it in place.
- When a design choice isn't settled by DESIGN.md or by an existing
  pattern in `LecturesCode/Utils`, surface the tradeoff briefly rather
  than picking silently — this document (and the design doc) are meant to
  capture *decisions*, not just code.
