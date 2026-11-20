defmodule ElixirLibrary do
  @moduledoc """
  Teaching library for LINFO2345 (Distributed Systems, UCLouvain).

  This module has no functions of its own — it's an entry point for
  orientation. The library's actual public API (`DESIGN.md` §4) lives in
  three submodules, each a generalization of a same-named module already
  proven out in `LecturesCode/Utils/`:

    * `ElixirLibrary.ExperimentController` — `run/6` spawns and
      orchestrates a fixed set of linked core/driver peer pairs (start/
      work/stop handshake, crash planning, result collection); a student
      supplies the three closures (`core_fun`, `driver_fun`,
      `work_command_fun`) that make it a specific protocol. Also exposes
      `plan_crashes/5`, the pure piece of that orchestration that decides
      which nodes crash and when.
    * `ElixirLibrary.DistributionEmulator` — `send_m/2` is how a core or
      driver spawned by `run/6` sends a message to another peer: delayed
      by synthetic network-coordinate latency, and subject to that node's
      own crash/loss conditions. Also exposes `coordinate/1`, the pure
      2-D-coordinate derivation `send_m/2`'s latency math is built on.
    * `ElixirLibrary.Peer` — small helpers (`node_id/0`, `node_name/0`,
      `finish/3`) usable from inside any core or driver `run/6` spawns,
      extracted from identical duplication across `LecturesCode`'s
      per-lecture driver modules. `ElixirLibrary.Peer.Faults` is the
      struct `run/6` uses internally to describe a node's crash/loss
      conditions before seeding them into its two processes.
    * `ElixirLibrary.Crypto` — key-pair generation for the `secp256k1`
      signatures used by the blockchain project.

  Every peer `run/6` spawns is **two linked processes** — a core that only
  ever sees a protocol's own messages, and a driver that only ever sees
  this library's start/work/stop control messages (`DESIGN.md` §5) — not
  one process doing both; see `ExperimentController`'s moduledoc for why
  that split is load-bearing, not incidental complexity.

  See `DESIGN.md` at the root of this repository for the current design,
  and `LecturesCode/` for the reference material this library generalizes.
  """
end
