defmodule ElixirLibrary.Peer do
  @moduledoc """
  Small helpers usable from inside any core or driver process spawned by
  `ElixirLibrary.ExperimentController.run/6` — they work identically
  whether called from a peer's core half or its driver half, since `run/6`
  seeds the same `:node_id` into both of a peer's process dictionaries at
  spawn time (see `DESIGN.md` §5.2).

  Extracted because `node_id/0` and `node_name/0` used to be redefined,
  verbatim, in more than one `LecturesCode` module
  (`06-Multicast/multicast_driver.ex`'s `node_id/0`/`node_name/0` and
  `00-Template/ring_example.ex`'s copies of the same two lines), and
  `finish/3` used to be duplicated, identically, in every driver
  (`00-Template/template_driver.ex`, `00-Template/ring_driver.ex`,
  `06-Multicast/multicast_driver.ex`). This is exactly the kind of
  identical, already-proven duplication this library's `Peer` extractions
  target (`DESIGN.md` §12) — not a speculative general-purpose toolkit.
  """

  @doc """
  This process's own node id, `1..number_of_nodes`. Reads `:node_id` out
  of the *calling* process's own dictionary — works identically whether
  called from a peer's core or its driver, since `run/6` seeds both.
  """
  @spec node_id() :: pos_integer()
  def node_id, do: Process.get(:node_id)

  @doc """
  `"node-\#{node_id()}"` — the lowercase, hyphenated form every existing
  log line, registered process name, and README example in `LecturesCode`
  already uses (`DESIGN.md` §3). Kept identical here so a student's own
  `IO.puts` lines stay grep-compatible with the existing `LecturesCode`
  transcripts and `analyze_multicast.py`.
  """
  @spec node_name() :: String.t()
  def node_name, do: "node-#{node_id()}"

  @doc """
  The three-step clean stop every `driver_fun` passed to `run/6` performs
  before reporting back to the master, in this exact order:

    1. `Process.unlink(core_pid)`
    2. `Process.exit(core_pid, :kill)`
    3. `send(master, {:stopped, self(), result})`

  The unlink **must** come first. A peer's driver and core are linked for
  their whole life (`DESIGN.md` §5) precisely so a *real* crash on either
  side takes the other down too — but that same link would turn this
  otherwise-clean stop into an accidental crash if left in place: killing
  a still-linked core delivers an exit signal back to the driver over that
  link, which (absent `Process.flag(:trap_exit, true)`, which nothing here
  sets) would kill the driver too, before it ever gets to send its report.

  `result` must already be computed by the time this is called — the core
  no longer exists to ask afterward. The common pattern, used throughout
  `LecturesCode`, is to read it out of the core's own process dictionary
  right before calling this, via `Process.info(core_pid, :dictionary)` (see
  `LecturesCode/06-Multicast/multicast_driver.ex` and
  `LecturesCode/00-Template/README.md`'s walkthrough, step 3).
  """
  @spec finish(master :: pid(), core_pid :: pid(), result :: term()) :: :ok
  def finish(master, core_pid, result) do
    Process.unlink(core_pid)
    Process.exit(core_pid, :kill)
    send(master, {:stopped, self(), result})
    :ok
  end
end
