# ElixirLibrary — Design Document

| | |
|---|---|
| **Authors**       | Pigaglio Matthieu |
| **Date**          | 2026 |
| **Version**       | v0.1 |
| **Status**        | Draft |

---

## 1. Overview

*One paragraph: what does this library do, and why would someone use it?*

This library give function to implement node, latency and fault management for a master course on distributed system.

- **Problem statement**: The library give a template for a node in a distributed system network. We can configure what the node run, latency based on network coordinate and implement a system to create fault for the node

- **Approach in one sentence**: The library is for a master course where student implement several type of distributed system

## 2. Scope & Non-Goals

**In scope**
- Course on distributed system

**Out of scope / non-goals**
- cross-datacenter partitioning, security/auth

## 3. System Model

- **Nodes**: a node's identity is its integer index, `1..number_of_nodes`
  (prose in this document refers to a node as `Node<N>`, e.g. `Node01` —
  this is identity notation only, not a literal string anywhere in the
  code or logs; every registered process name and log line uses the
  lowercase, hyphenated form inherited from `LecturesCode`, `node-<n>`/
  `node-<n>-driver`, and this document uses that same form wherever it
  shows code, diagrams, or message shapes, to stay grep-compatible with
  the existing `LecturesCode` transcripts and `analyze_multicast.py`).
  Membership is static and full: every core learns the complete list of
  every other peer's core pid (`core_pids`, in `node-1`..`node-N` order),
  not a subset, delivered once as part of the work command after every
  peer's driver has acknowledged `{:started, ...}` (see §4, §6.1). There
  is no dynamic join/leave.
- **Network**: network latency is based on synthetic 2-D network
  coordinates. Each node's coordinate is derived locally and
  deterministically from its node id plus a shared seed and space size —
  no coordination between nodes is needed to agree on distances. A node
  emulates the latency of a send by delaying delivery, not by blocking the
  sender.
- **Failure model**: nodes fail stop. A run can configure, in advance,
  whether and when a node fails on purpose: at a random elapsed-time
  deadline, or deterministically after a node's Nth send.


## 4. Public API

### 4.1 Shape: closures over `run/6`, not a behaviour

The library's contract is three functions a student writes as closures
(`core_fun`, `driver_fun`, `work_command_fun`) and passes to
`ElixirLibrary.ExperimentController.run/6`, which owns spawning, linking,
the start/work/stop handshake, and result collection. This is a direct
generalization of `LecturesCode/Utils/experiment_controller.ex`'s
`ExperimentController.run/6` — same signature, same semantics, moved into
the library's own namespace.

This was a real design choice, not the default: an Elixir `behaviour`
(`@callback core/0`, `@callback driver/2`, ...) was considered and
rejected, for a concrete reason visible in `LecturesCode` itself, not just
a general preference. `LecturesCode/00-Template/ring_driver.ex`'s
`RingDriver.driver/2` does not just wait for `{:stop, master}` the way
every other example's driver does — it races the core's own `:done`
signal against `{:stop, master}`, because a ring relay is finished the
instant it has forwarded, well before the experiment's fixed run length.
A behaviour with a fixed `handle_stop/2`-shaped callback would either not
support that race at all, or would need to grow a second callback plus a
way to express "either of these two things ends this peer" in its own
contract — machinery whose only job is to re-express what one `receive`
with two clauses already says directly. Closures keep the actual
`send`/`receive` mechanics of the core/driver split fully visible in the
student's own code, which matches this library's pedagogical priority
(CLAUDE.md: *"students will read this to learn Elixir and distributed
systems simultaneously"*) — a callback-dispatch layer would hide exactly
the mailbox behavior the course wants visible. If, once more protocols
exist, an actual step turns out to be identical across all of them (not
just similarly-shaped), the response is to extract that one step as a
library helper function — as §4.2 already does for `Peer.node_id/0`,
`Peer.node_name/0`, and `Peer.finish/3` — not to force every driver
through one rigid callback shape.

### 4.2 Functions

| Function | Args | Returns | Notes |
|---|---|---|---|
| `ElixirLibrary.ExperimentController.run/6` | `number_of_nodes :: pos_integer, core_fun :: (-> any), driver_fun :: (pid, pid -> any), work_command_fun :: ([pid] -> term), running_time :: non_neg_integer (ms), opts :: keyword` | `{results, crashed}` — `results :: %{pid => term}` keyed by driver pid, `crashed :: non_neg_integer` | Spawns `number_of_nodes` **linked** core/driver process pairs (§5). Runs `core_fun.()` in each core — it must handle only protocol messages. Runs `driver_fun.(master, core_pid)` in each driver — it must `send(master, {:started, self()})`, then eventually `send(master, {:stopped, self(), result})` before terminating normally (typically via `Peer.finish/3`). Calls `work_command_fun.(core_pids)` once, after every driver has acked `{:started, ...}`, and sends its result verbatim to every driver — `core_pids` is the full membership list in `node-1..node-N` order (§3). Sleeps `running_time` ms, then sends `{:stop, master}` to every driver. Every driver is monitored, so `run/6` always returns once every driver is accounted for — a crash can never be mistaken for a hang. Raises `ArgumentError` if `opts[:crash_node]`/`opts[:loss_node]` is outside `1..number_of_nodes`, or if `opts[:loss_rate]`/`opts[:loss_node_rate]` is outside `0..100`. **Not safe to call concurrently within one VM** — see §10 (global `Application` env + global process registration). |
| `ElixirLibrary.ExperimentController.plan_crashes/5` | `seed :: integer, number_of_nodes :: pos_integer, crash_count :: non_neg_integer, crash_start :: non_neg_integer, crash_end :: non_neg_integer` | `%{node_id => crash_at_ms}` | Pulled out of `run/6` and made public specifically so the one genuinely seed-deterministic piece of orchestration — *which* nodes crash and at *what deadline* — is unit-testable without spawning anything (§10). Pure function of its five arguments; raises `ArgumentError` if `crash_count > number_of_nodes`. `run/6` calls this internally and seeds each chosen node's `:crash_at` into both its core's and driver's process dictionary (§5.2). |
| `ElixirLibrary.DistributionEmulator.send_m/2` | `destination :: pid, message :: term` | `:ok` (always — a dropped, lost, or crash-aborted send is not an error) | Must be called from inside a core or driver process spawned by `run/6` (reads `:node_id` from the caller's own process dictionary and the destination's). Delays delivery by `round(euclidean(coordinate(sender_id), coordinate(destination_id)))` ms. Before sending, independently checks this call's own crash trigger (`:crash_after_sends` count, else `:crash_at` deadline) and rolls this node's `:loss_rate`; a message to an already-crashed destination, or one that loses its roll, is simply never delivered. Both the coordinates and the loss roll are reproducible from `opts[:seed]`. |
| `ElixirLibrary.DistributionEmulator.coordinate/1` | `node_id :: pos_integer` | `{x :: float, y :: float}` | The node's synthetic 2-D coordinate — deterministic from `node_id` plus the `:coordinate_seed`/`:coordinate_space` values `run/6` sets in the `:elixir_library` application environment before any peer starts. Exposed publicly (it was private in `LecturesCode`) specifically so the latency math is unit-testable directly — `round(euclidean(coordinate(a), coordinate(b)))` — without needing two live processes (§10). |
| `ElixirLibrary.Peer.node_id/0` | none | `pos_integer` | This process's own node id, `1..number_of_nodes`. Reads `:node_id` out of the calling process's own dictionary, seeded by `run/6` in both a peer's core and driver at spawn time — works identically from either. Replaces the `def node_id, do: Process.get(:node_id)` one-liner `LecturesCode/06-Multicast/multicast_driver.ex` and `LecturesCode/00-Template/ring_example.ex` each currently redefine themselves, verbatim. |
| `ElixirLibrary.Peer.node_name/0` | none | `String.t` | `"node-#{node_id()}"` — the same lowercase, hyphenated form every existing log line, registered name, and README example already uses (see §3). Replaces the identical `def node_name, do: "node-#{node_id()}"` in the same two files. |
| `ElixirLibrary.Peer.finish/3` | `master :: pid, core_pid :: pid, result :: term` | `:ok` | The three-step clean stop every `driver_fun` performs, in this exact order: `Process.unlink(core_pid)`, then `Process.exit(core_pid, :kill)`, then `send(master, {:stopped, self(), result})`. The unlink **must** come first — killing a still-linked core delivers an exit signal back to the driver over that same link, which (absent trap_exit) would kill the driver too, before it ever reports. `result` must already be computed by the time `finish/3` is called (typically read out of the core's process dictionary via `Process.info(core_pid, :dictionary)`, as `multicast_driver.ex` and the Template README step 3 do) — the core no longer exists to ask afterward. Extracted because every driver in `LecturesCode` (`template_driver.ex`, `ring_driver.ex`, `multicast_driver.ex`) implements exactly these three steps, in exactly this order, identically. |

### 4.3 `opts` accepted by `run/6`

Unchanged from `ExperimentController.run/6`: `:seed` (default: random,
printed at startup), `:space_size` (default `100`), `:crash_count`
(default `0`), `:crash_start` (default `0`), `:crash_end` (default
`running_time`), `:crash_node`, `:crash_after_sends`, `:loss_rate`
(default `0`), `:loss_node`, `:loss_node_rate` — see §9 for how these map
onto the planned YAML config.

### 4.4 Error/return conventions

No `{:ok, term}`/`{:error, reason}` tagged tuples in this API — matching
`LecturesCode`, invalid `opts` raise `ArgumentError` immediately (a
student's typo should fail loudly at experiment setup, not surface later
as a silent `{:error, ...}` a driver has to remember to check), and
runtime outcomes (a crashed peer, a dropped message) are represented as
data in `run/6`'s return value (`crashed`) or simply as "nothing arrived",
never as an error tuple — there is no failure mode here that isn't either
a caller mistake (raise) or a first-class simulated event the whole
library exists to model (data).

## 5. Architecture

No supervision tree and no GenServers by design (§4.1) — every peer is a
pair of plain, linked processes spawned directly by
`ElixirLibrary.ExperimentController.run/6`, and
`ElixirLibrary.DistributionEmulator` is the only thing either of them
talks to besides each other and the master.

```mermaid
graph TB
  EC["ExperimentController.run/6<br/>(the master / calling process)"]

  subgraph "peer node-i"
    Di["driver (node-i-driver)<br/>runs driver_fun.(master, core_pid)<br/>only ever sees start/work/stop"]
    Ci["core (node-i)<br/>runs core_fun.()<br/>only ever sees protocol messages"]
    Di -- linked --- Ci
  end

  subgraph "peer node-j"
    Dj["driver (node-j-driver)"]
    Cj["core (node-j)"]
    Dj -- linked --- Cj
  end

  EC -- "{:start, master}" --> Di
  Di -- "{:started, self()}" --> EC
  EC -- "work command<br/>(work_command_fun.(core_pids))" --> Di
  EC -- "{:stop, master}" --> Di
  Di -- "{:stopped, self(), result}<br/>via Peer.finish/3" --> EC

  Di -. "optional one-time setup<br/>e.g. {:next_hop, next_pid, self()}" .-> Ci
  Ci <-- "protocol messages<br/>via DistributionEmulator.send_m/2" --> Cj
```

A driver's mailbox only ever receives the library's own control messages
(§6.1); a core's mailbox only ever receives protocol messages a driver or
another core addressed to it directly (§6.1's last row). The link between
a peer's two processes is what makes "this peer is down" a single fact
instead of two: either process crashing — a real bug, or a planned crash
via `DistributionEmulator` — takes the other down with it, so a dead core
can never keep silently answering, and a dead driver can never leave its
core orphaned and unaccounted for. `run/6` only monitors drivers (never
cores) precisely because that link makes a core's fate fully determined by
its driver's.

### 5.2 State

There is no per-process OTP state struct threaded through `handle_call`/
`handle_cast` here — by design (§4.1), a core's or driver's "state" is
just its own local function variables, exactly as visible as they'd be in
any plain recursive Elixir function. The library's actual state surface is
narrower: the fields `run/6` seeds into each spawned process's **own
process dictionary** before it runs `core_fun`/`driver_fun`, which is what
`DistributionEmulator` and `Peer` read back.

| Key | Set on | Set by | Meaning |
|---|---|---|---|
| `:node_id` | core and driver | `run/6`, at spawn | This process's node id, `1..number_of_nodes` — read by `Peer.node_id/0` and `DistributionEmulator` (`self()`'s and the destination's). |
| `:crash_at` | core and driver, identically | `run/6`, from `plan_crashes/5`, only if this node was chosen | Elapsed-time deadline (ms); this node crashes the next time *either* of its two processes calls `send_m/2` at or after this deadline. Identical in both processes because crashing is a property of the node, not of whichever process happens to send. |
| `:crash_after_sends` | **driver only** | `run/6`, only if `opts[:crash_node] == this node's id` | This node's driver crashes right after its Nth call to `send_m/2` while originating work — counts only the driver's own sends, never a core's forwarding, since only a driver ever *originates* the work command's sends. |
| `:loss_rate` | core and driver, identically | `run/6` | Integer percentage (`0..100`); independently rolled on every `send_m/2` call this process makes. |
| `:send_count` | core and driver, independently | `DistributionEmulator`, incremented on every `send_m/2` call | How many times *this* process has called `send_m/2` — what `:crash_after_sends` counts against, and part of the seed for that call's loss roll. |

Any other process dictionary key (e.g. `multicast_driver.ex`'s
`:delivered`, read by its driver at stop time) belongs to the student's
protocol, not the library — `Peer`/`DistributionEmulator` never read or
write anything outside the five keys above.

`ElixirLibrary.Peer.Faults` is the internal value `run/6` computes once
per node (before spawning) and seeds into the dictionary keys above —
replacing today's ad hoc map literal in
`LecturesCode/Utils/experiment_controller.ex`'s private `node_faults/6`
with a documented struct:

```elixir
defmodule ElixirLibrary.Peer.Faults do
  @moduledoc """
  What run/6 decides, per node, before any peer spawns: whether and how it
  fails. Not itself stored anywhere as a struct at runtime — its three
  fields are unpacked into the flat process-dictionary keys in the table
  above, which is what DistributionEmulator actually reads.
  """
  defstruct crash_at: nil, crash_after_sends: nil, loss_rate: 0

  @type t :: %__MODULE__{
          crash_at: non_neg_integer() | nil,
          crash_after_sends: pos_integer() | nil,
          loss_rate: 0..100
        }
end
```

## 6. Protocol Design

This library does not ship a distributed protocol of its own — it's a
substrate students build one on top of (reliable broadcast, multicast
flavors, leader election, ring/token protocols, etc., per CLAUDE.md).
What follows is the *library's own* control-plane protocol: the fixed
start/work/stop handshake between `ExperimentController.run/6` and every
peer's driver (§4, §5). A student's own protocol messages — whatever
shape `core_fun`/`driver_fun` choose — are a separate, orthogonal message
space that never appears in this section; the last row below exists only
to mark where the library's control plane ends and a protocol's own
begins.

### 6.1 Messages

| Message | Sender → Receiver | Payload | Purpose |
|---|---|---|---|
| `{:start, master}` | `ExperimentController.run/6` → each peer's driver | `master` — the orchestrating process's pid | Tells a freshly spawned driver to begin: ack the handshake, then wait for the work command. |
| `{:started, self()}` | driver → `run/6` | driver's own pid | Acks that this driver (and its already-spawned, already-linked core) are ready. `run/6` waits for exactly one per peer before computing and sending the work command. |
| work command *(opaque to the library)* | `run/6` → each driver | whatever `work_command_fun.(core_pids)` returns, sent verbatim — e.g. `:go`, `{:ring_go, core_pids}`, `{:multicast, core_pids, n, wait}` | Tells every driver to begin whatever this protocol's peers actually do. Typically carries `core_pids` (§3) so the protocol can address other peers' cores directly. |
| `{:stop, master}` | `run/6` → each driver | `master` — the same pid the driver already holds from `{:start, ...}` | Tells a driver the experiment's fixed `running_time` has elapsed; the driver must stop its core and report, via `Peer.finish/3`. |
| `{:stopped, self(), result}` | driver → `run/6` | driver's own pid, `result` — whatever `driver_fun` decided to report (opaque to the library) | The driver's one and only reply, sent immediately before it terminates normally. `run/6` records it in `results`, keyed by driver pid (§4.2). |
| `{:DOWN, ref, :process, pid, reason}` | the Erlang runtime → `run/6` | standard monitor message | Not sent by this library — the actual signal `run/6` waits on (having monitored every driver) to detect a driver that terminated *without* ever sending `{:stopped, ...}` (a planned crash, a crashed core propagated over the link, or a bug), and count it in `crashed` instead of waiting for it forever. |
| protocol message *(opaque to the library)* | core ↔ core, or driver → its own core once, via `Peer.node_id/0`/`send_m/2` | student-defined | Not part of this library's control plane. Addressed directly between core pids drawn from the work command's `core_pids`; shown here only as the boundary — everything above this row is the library's contract, everything below it is the student's. |

### 6.2 State machine / message flow

The happy path for one peer, combining §4's contract and §5's diagram —
the same six library messages from §6.1, in the order they actually occur:

```mermaid
sequenceDiagram
  participant EC as ExperimentController.run/6
  participant D as driver (node-i-driver)
  participant C as core (node-i)

  EC->>D: {:start, master}
  D->>EC: {:started, self()}
  Note over EC: waits for one {:started, ...}<br/>per peer, then builds the<br/>work command from core_pids
  EC->>D: work command
  D-->>C: optional one-time setup<br/>(e.g. {:next_hop, next_pid, self()})
  Note over C: protocol messages,<br/>core <-> core, via send_m/2<br/>(outside the library's control plane)
  Note over EC: sleeps running_time ms
  EC->>D: {:stop, master}
  D->>C: Process.unlink/1, then<br/>Process.exit(core_pid, :kill)
  D->>EC: {:stopped, self(), result}
```

One documented deviation from this happy path exists already in
`LecturesCode`: `RingDriver.driver/2` (§4.1) doesn't wait only for
`{:stop, master}` before calling `finish/3` — it races that against its
own core's `:done` signal, since a ring relay (or the node that started
the token) is finished the moment its own one-hop job is done, which is
normally well before `running_time` elapses. That race is legal and
expected under this design: `driver_fun` owns its own `receive`, so it
can always add a protocol-specific early-exit clause alongside
`{:stop, master}`, as long as it still calls `Peer.finish/3` exactly
once either way.



## 9. Configuration & Deployment

Configuration is driven from a YAML file (not implemented anywhere in
`LecturesCode` — new design surface, per CLAUDE.md — the loading mechanism
itself is devops's remit, not dev's). Whatever the file's schema turns out
to look like, its job is to supply exactly the values `run/6`'s caller
already needs today: `number_of_nodes`, `running_time`, and the `opts` keys
listed in §4.3 (`seed`, `space_size`, `crash_count`, `crash_start`,
`crash_end`, `crash_node`, `crash_after_sends`, `loss_rate`, `loss_node`,
`loss_node_rate`) — a YAML loader's contract is "produce these same
arguments", not a new configuration surface of its own.

## 10. Testing Strategy

The mechanics under test split into two layers with very different
determinism guarantees, and the test plan below is organized around that
split rather than by module — conflating them produces a suite that's
either too weak (asserting nothing about reproducibility) or flaky
(asserting exact values the simulator never promised).

**Deterministic from a seed — pin exact values:**
- `DistributionEmulator.coordinate/1`: given a fixed
  `{seed, space_size, node_id}` (set directly via
  `Application.put_env(:elixir_library, ...)`, no process spawning
  needed), assert the exact `{x, y}` returned — this
  pins the `:rand.seed(:exsss, {seed, node_id, 0})` derivation as a
  regression check.
- Latency: `round(euclidean(coordinate(a), coordinate(b)))` for known
  coordinate pairs — symmetric, and matches the worked `--space-size`
  scaling examples in `LecturesCode/00-Template/README.md` Part 3.
- `ExperimentController.plan_crashes/5` (§4.2): same
  `{seed, number_of_nodes, crash_count, crash_start, crash_end}` in →
  same `%{node_id => crash_at}` out, every time, with no process
  involved. Also: `crash_count > number_of_nodes` raises `ArgumentError`.
- The per-`send_m/2`-call loss roll: same `{seed, node_id, send_count}` →
  same drop/keep decision (mirrors `DistributionEmulator`'s own
  `:rand.seed(:exsss, {seed, node_id, attempt})` call).
- `crash_after_sends`: a node crashes right after its Nth `send_m/2` call
  and never on any other — this trigger is a send count, not a clock, so
  it is exactly reproducible and safe to assert on precisely (the
  `LecturesCode/06-Multicast/README.md` worked example — `node-1` crashing
  right after reaching only itself and `node-2` — is a good template
  scenario to port).

**Not deterministic across runs — assert contracts, not values:**
- Anything depending on `:crash_at` (a *deadline*, not a timer: a node
  with nothing left to send at or after its deadline never actually
  crashes — real scheduling decides whether it gets there in time) or on
  wall-clock message interleaving. Don't assert an exact `results` map or
  an exact `crashed` count when `crash_count`/`crash_start`/`crash_end`
  are involved; assert instead that `crashed` only counts drivers that
  never sent `{:stopped, ...}`, that every crashed node was one
  `plan_crashes/5` actually chose, and that `run/6` still returns (doesn't
  hang) within a bounded time.
- Per-peer delivered counts in a live multi-peer protocol test (message
  arrival order is genuinely racy, per
  `LecturesCode/06-Multicast/README.md`'s own "exactly where `CRASHES`
  prints ... varies run to run" note) — assert totals/bounds/properties
  (e.g. "every non-crashed peer's
  result is present", "the delivered count for a crash-free run with loss
  rate 0 equals `number_of_nodes^2`"), not one specific interleaving.

**Controller orchestration / contract tests** (using trivial no-op
`core_fun`/`driver_fun` closures, so these test `run/6` itself, not any
protocol):
- `results` is keyed by driver pid, contains one entry per driver that
  replied `{:stopped, ...}`, and never contains an entry for a driver that
  crashed.
- `crashed` equals the number of monitored drivers whose `:DOWN` arrived
  without a prior `{:stopped, ...}` from that same pid — exercise this
  with `crash_count > 0` and separately with `crash_node`/
  `crash_after_sends`, confirming both trigger paths are actually counted.
- `run/6` always returns — never hangs — once `running_time` has elapsed
  and every driver is accounted for; wrap the call in a test-level timeout
  to turn a real hang into a fast test failure instead of a stuck suite.
- Argument validation: `crash_node`/`loss_node` outside `1..number_of_nodes`
  and `loss_rate`/`loss_node_rate` outside `0..100` each raise
  `ArgumentError` (mirrors the `raise` calls already in `run/6`, §4.2).
- **Every test that calls `run/6` must run with `async: false`.** `run/6`
  writes `:coordinate_seed`/`:coordinate_space`/`:experiment_start` into
  the (VM-global) `:elixir_library` application environment and registers
  global names (`:"node-<id>"`, `:"node-<id>-driver"`); two `run/6` calls
  live at once in one VM would clobber each other's coordinates and fail
  registration outright. This is a real constraint on the test suite's
  structure, not just a style preference — call it out explicitly in
  `test_helper.exs`/module tags once the suite exists.

**Integration-style tests, and the relationship to LecturesCode's bash
harnesses:** `LecturesCode`'s `test_*.sh` scripts (`experiment_controller.sh`
+ per-lecture flags) are a CLI-driven, eyeball-the-transcript workflow —
run it, read the printed `SENDS`/`DELIVERS`/`CRASHES`/`DROPS` lines,
optionally pipe through `analyze_multicast.py`. That workflow stays useful
for classroom demos (seeing a run happen) but isn't what should carry this
library's correctness signal in CI: `mix test` should instead exercise a
real worked protocol (the ring example is a natural first port, being
already small and fully specified in `LecturesCode/00-Template/`) end to
end by calling `ExperimentController.run/6` directly and asserting on the
returned `{results, crashed}` tuple — e.g. "with 5 peers, no faults, every
peer's result is `:ok`, and `crashed == 0`" — rather than parsing stdout.
Building/maintaining the actual bash launchers (if kept at all, as
optional CLI smoke tests/demos) is devops's remit per `CLAUDE_manager.md`;
dev's `mix test` suite should not depend on shelling out to them.

## 11. Performance & Limitations

Performance is explicitly a distant third priority behind pedagogical
clarity and correctness (CLAUDE.md) — this section records known
limitations, not tuning targets.

- **Single BEAM VM only**: every peer, core and driver alike, runs as a
  plain process on the one VM that calls `run/6` — there is no real
  distributed-Erlang multi-node deployment yet (see §12). "Latency" is
  entirely emulated via `Process.sleep/1` inside a spawned relay process
  per `send_m/2` call; it costs one extra lightweight process per message
  in flight, not real network I/O.
- **Scalability is BEAM-process-bound, not benchmarked**: the BEAM
  comfortably runs many thousands of lightweight processes, so
  `number_of_nodes` in the tens to low hundreds (this course's actual
  usage) is not a concern; no number has been measured or is claimed as a
  tested ceiling, and very large `number_of_nodes` combined with a high
  `messages_per_client`/low `waiting_time` mainly stresses `IO.puts`-based
  logging volume and scheduler fairness before it stresses the process
  model itself.
- **`--space-size` trades realism for run length**: since latency is
  Euclidean distance in a `space_size × space_size` square, a large
  `space_size` can push a protocol's completion past a fixed
  `running_time` entirely (see the `--space-size 1000` example in
  `LecturesCode/00-Template/README.md`, where the ring never closes before
  `{:stop, master}` fires) — this is expected simulator behavior, not a
  bug, but it means `running_time` and `space_size` are not independent
  choices when designing an experiment.
- **No back-pressure**: `send_m/2` spawns a fresh process per outgoing
  message with no bound on how many can be in flight at once; a protocol
  that fans out aggressively (e.g. very high `messages_per_client` with
  `waiting_time` near `0`) can transiently spawn a large number of
  in-flight delivery processes. Acceptable for coursework-scale
  experiments; not a concern this library tries to solve.

## 12. Future Work

Deferred items, carried over from `LecturesCode/06-Multicast/README.md`'s
own "Future Improvements" (already-identified gaps in the material this
library generalizes, not new speculation) plus what this design pass
surfaced:

- **Real distributed nodes**: run peers on separate, genuinely distributed
  Erlang/Elixir nodes instead of one-VM-many-processes, replacing the
  fixed local `core_pids` membership list with an actual membership/
  discovery mechanism. Needs: real node naming/cookies, a bootstrap
  handshake, and rethinking `DistributionEmulator`'s coordinate-based delay
  as a *floor* on top of genuine network latency rather than a full
  substitute for it.
- **Failure detection / dynamic membership**: today membership is static
  for a run's whole lifetime (§3); no failure detector exists, so e.g. an
  atomic-broadcast sequencer (`LecturesCode/06-Multicast/a_multicast.ex`)
  has no way to recover if its designated sequencer node crashes. Adding
  one is real design surface, not an extraction.
- **YAML config loader** (§9): schema and loading mechanism not yet
  implemented anywhere; devops's remit once started (`CLAUDE_manager.md`).
  This document only commits to the loader's *output* matching §4.3's
  `run/6` arguments, not its file format.
- **Further `Peer` extractions**: §4.2 only promotes what's already
  identically duplicated across multiple `LecturesCode` modules
  (`node_id/0`, `node_name/0`, `finish/3`). If building out more protocols
  on this library surfaces more exact duplication (e.g. the "read a result
  out of the core's process dictionary" step noted in §4.2's `finish/3`
  row), extract it the same way — one targeted helper at a time, not a
  speculative general-purpose toolkit up front.
- **Message loss beyond what `DistributionEmulator` already models**:
  duplicate sends and reordering-independent corruption are not modeled;
  only outright drop and coordinate-based delay are.

## 13. References

- Use files in directory LecturesCode as a reference
