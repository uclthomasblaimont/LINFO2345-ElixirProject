# ElixirLibrary

A teaching library for **LINFO2345** (Distributed Systems, UCLouvain).

## What this is

`ElixirLibrary` is a small substrate for implementing distributed
algorithms as coursework: it spawns and orchestrates a fixed set of
peers, gives them synthetic network latency, and can inject crashes and
message loss on demand, so a student writes the *protocol* (reliable
broadcast, multicast, leader election, ring/token passing, shortest-path,
...) instead of reinventing peer bookkeeping every time. It's a
generalization of the reusable parts of `LecturesCode/` — the per-lecture
exercises this same course used to hand out separately, each with its own
copy of this plumbing — pulled out into one documented library so future
protocols build on it instead of copy-pasting it.

It ships no protocol of its own. `ElixirLibrary.ExperimentController`,
`ElixirLibrary.DistributionEmulator`, `ElixirLibrary.Peer`, and
`ElixirLibrary.Crypto` are the public helpers; everything algorithm-specific
is code you write.

## Requirements

- Elixir `~> 1.15` (the constraint declared in `mix.exs`). No OTP version
  is pinned explicitly — any OTP release that Elixir 1.15+ supports
  should work.

## Installing it in your own project

This library is **not published to Hex**, and this repository isn't a git
remote you can point `git:` at yet either — so, at least for now, the
practical way to depend on it from your own coursework project is a
`path:` dependency in that project's `mix.exs`:

```elixir
defp deps do
  [
    {:elixir_library, path: "../elixir-library"}
  ]
end
```

(adjust the relative path to wherever you checked this repo out next to
your own project). If/when this repo grows a git remote, a `git:`
dependency would work the same way and travel better than a local path.

Neither `DESIGN.md` nor `mix.exs` settles this explicitly (there's no
`package/0` in `mix.exs`, i.e. no Hex metadata), so this is a judgment
call, not a documented decision — made to match how `LecturesCode/`
already works: each lecture's folder is its own small program that reads
peer/latency/fault plumbing from one shared place (`LecturesCode/Utils/`),
not a package installed via a manifest.

The other option, useful while you're still learning the API or for a
short exercise, is to build directly inside *this* repo: add a module
under `lib/`, `test/`, or a scratch `.exs` script, and run it with
`iex -S mix` or `mix run your_script.exs` — same as the quickstart below.

## Quickstart: a do-nothing 3-peer experiment

The smallest possible experiment: three peers that start, do nothing, and
stop cleanly — the same baseline `LecturesCode/00-Template/` builds from,
written against the real `ElixirLibrary` API. Save this as a script (e.g.
`quickstart.exs`) and run it with `mix run quickstart.exs` (from inside
this repo, or from a project with `elixir_library` as a dependency), or
paste it into `iex -S mix`:

```elixir
alias ElixirLibrary.{ExperimentController, Peer}

# The "core": runs your protocol. This one has no protocol messages at
# all, so its receive block never matches anything and just blocks — the
# driver kills it directly on stop (see driver_fun below), it never needs
# a message of its own to know to shut down.
core_fun = fn ->
  receive do
  end
end

# The "driver": talks to the experiment (start/work/stop), never to
# another peer's protocol directly.
driver_fun = fn master, core_pid ->
  send(master, {:started, self()})

  receive do
    :go -> :ok
  end

  receive do
    {:stop, ^master} -> Peer.finish(master, core_pid, :ok)
  end
end

# Sent once, to every driver, after all peers have started.
work_command_fun = fn _core_pids -> :go end

{results, crashed} =
  ExperimentController.run(3, core_fun, driver_fun, work_command_fun, 1_000, seed: 1)

IO.inspect(results, label: "results")
IO.inspect(crashed, label: "crashed")
```

Running it prints something like:

```
Using coordinate seed: 1
results: %{#PID<0.176.0> => :ok, #PID<0.178.0> => :ok, #PID<0.180.0> => :ok}
crashed: 0
```

Three pids, each reporting `:ok`, zero crashes — three peers spawned,
handshook, waited `1_000` ms doing nothing, and shut down cleanly.

`seed: 1` is what makes the coordinates above (and any loss rolls)
reproducible across runs — omit it and `run/6` picks a random one and
prints it. The other advertised capabilities are `opts` you didn't pass
here: `space_size:` scales synthetic network latency, `crash_count:`/
`crash_node:` inject crashes, `loss_rate:`/`loss_node:` inject message
loss — the full list is in `DESIGN.md` §4.3.

When `{:stop, master}` arrives, the driver — not the controller — is what
tears its own core down: `Peer.finish/3` unlinks the core *first*, then
kills it, then reports. The unlink has to come first, because a peer's
core and driver stay linked for the whole run so a *real* crash on either
side takes the other down too; killing a still-linked core would send
that same exit signal back to the driver and take it down before it ever
gets to report `{:stopped, ...}`.

### Why two processes per peer

Each peer above is actually two *linked* processes, not one:
`ExperimentController.run/6` runs `core_fun` in one and `driver_fun` in
the other. This isn't incidental — an Elixir process has one mailbox and
`receive` is selective, so a single process mixing your protocol's
messages with the experiment's `{:stop, master}` could get stuck forever
if a control message arrived while it was blocked waiting on a protocol
message that never comes. Splitting them means neither can starve the
other. See `ElixirLibrary.ExperimentController`'s moduledoc (`mix docs`,
or read `lib/elixir_library/experiment_controller.ex` directly) and
`LecturesCode/00-Template/README.md`'s "Why two processes per peer, not
one" for the fuller argument.

### Where `send_m/2` fits in

The do-nothing example above never sends anything between peers, so it
never calls `DistributionEmulator.send_m/2` — but any real protocol will.
Call it from inside a core or driver spawned by `run/6`:

```elixir
ElixirLibrary.DistributionEmulator.send_m(some_peer_core_pid, {:my_message, Peer.node_id(), payload})
```

It always returns `:ok` immediately; delivery itself is delayed by
synthetic network latency (and can be dropped, or aborted by a planned
crash) inside a short-lived helper process, so your caller never blocks
on the network. It must be called from a core/driver `run/6` spawned,
since it reads `:node_id` off both the caller's and the destination's
process dictionary. For a worked example that actually uses it, see the
ring protocol — either the real-API port in `examples/ring/` (runnable via
`mix run examples/ring/run.exs`), or the original in
`LecturesCode/00-Template/` (`ring_example.ex` + `ring_driver.ex`).

## Where to go next

- **`DESIGN.md`** — the full design/architecture document: system model,
  the complete public API reference (§4), the on-the-wire control
  messages (§6), state layout (§5), testing strategy (§10), and known
  limitations (§11). Denser than this README on purpose — read it when
  you want the *why* behind a design choice, not before your first run.
- **`examples/ring/`** — a worked example that actually sends: the same
  token-ring protocol described above ("Where `send_m/2` fits in"), ported
  onto the real
  `ElixirLibrary.*` API (`ExperimentController.run/6`,
  `DistributionEmulator.send_m/2`, `Peer.node_id/0`/`node_name/0`/
  `finish/3`) instead of the pre-library, per-lecture modules. Run it with
  `mix run examples/ring/run.exs` from this repo — deterministic by
  default (fixed seed), with commented-out variations in `run.exs` to try
  latency/crash/loss effects the way `LecturesCode/00-Template/README.md`
  Part 3 demonstrates. This is a demo *consuming* the library's public
  API, not part of it, which is why it lives under `examples/`, outside
  `lib/`.
- **`LecturesCode/`** — worked reference protocols this library
  generalizes: `00-Template/` (the original ring example, and the
  template this quickstart mirrors, with the most heavily-annotated
  walkthrough of the two), `01-Foundations/` (a reliable channel with
  retries), `06-Multicast/` (several multicast flavors, including one
  with a designated sequencer). Their APIs predate this library (they
  call `ExperimentController`/`DistributionEmulator`/`TemplateCore`-style
  modules directly rather than through `ElixirLibrary.*`), but the
  protocol logic and the READMEs' explanations still apply.

## Running tests / building docs

- `mix test` — runs the fast, deterministic suite.
- `mix test --include timing` — also runs the one timing-sensitive test
  (tagged `:timing`), excluded by default because it depends on a
  real crash deadline racing live scheduling rather than asserting exact,
  reproducible values.
- `mix docs` — builds HTML API docs (via ExDoc) from the library's
  `@moduledoc`/`@doc` content into `doc/`.
