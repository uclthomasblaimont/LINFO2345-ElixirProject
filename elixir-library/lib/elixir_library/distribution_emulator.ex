defmodule ElixirLibrary.DistributionEmulator do
  @moduledoc """
  Emulates network latency and, independently, crashes and message loss,
  for every `send_m/2` call a core or driver spawned by
  `ElixirLibrary.ExperimentController.run/6` makes. A send is *delayed*,
  never blocked: `send_m/2` returns immediately, and the actual delivery
  happens later, inside a short-lived helper process, after
  `Process.sleep/1`. That's what makes message reordering under load
  visible without needing an explicit network simulation — two messages
  sent back-to-back to different destinations can (and will) arrive out of
  send order, exactly as they might over a real, lossy network.

  Nothing here is protocol-specific: this module only ever looks at what
  `run/6` seeded into a process's own dictionary (`DESIGN.md` §5.2 —
  `:node_id`, `:crash_at`, `:crash_after_sends`, `:loss_rate`, and
  `:send_count`, which this module itself maintains) plus the
  `:coordinate_seed`/`:coordinate_space`/`:experiment_start` values `run/6`
  writes into the `:elixir_library` application environment once, before
  any peer spawns. No lecture- or protocol-specific module is referenced
  here, mirroring `LecturesCode/Utils/distribution_emulator.ex`.
  """

  @doc """
  Sends `message` to `destination`, after a delay derived from the
  Euclidean distance between the caller's and `destination`'s synthetic
  network coordinates (`coordinate/1`). Always returns `:ok`, even when the
  message is never actually delivered — a crash-aborted send, a send to an
  already-crashed destination, and a send dropped by this node's loss rate
  are all first-class simulated outcomes here, not errors (`DESIGN.md`
  §4.4); there is nothing for a caller to check or rescue.

  Must be called from inside a core or driver process spawned by
  `ExperimentController.run/6`: it reads `:node_id` (and this call's own
  fault state) out of the *caller's* process dictionary, and
  `destination`'s `:node_id` out of *its* process dictionary in turn — not
  from any registered name, so this works identically whether the caller
  or the destination is a peer's core or its driver.

  Every call first checks whether *this* send is the one that crashes the
  caller (`:crash_after_sends`, else `:crash_at` — see
  `ElixirLibrary.Peer.Faults`), then independently rolls this node's own
  `:loss_rate`. Both checks happen before latency is computed, so a
  crashed or unlucky sender never spawns a delivery process at all — the
  message truly never goes out, not merely "goes out but doesn't arrive".
  """
  @spec send_m(destination :: pid(), message :: term()) :: :ok
  def send_m(destination, message) do
    maybe_crash()

    # A crashed destination stays in the static membership list for the
    # rest of the run (§3 — membership never shrinks); a message to it is
    # simply lost, the same as on a real dead host. Computing latency reads
    # the destination's process dictionary, so this also covers the case
    # where it dies between this check and that read (e.g. its driver
    # crashes and the exit signal reaches it a moment later).
    case latency(self(), destination) do
      nil ->
        :ok

      delay ->
        if drop?() do
          log_drop(destination)
        else
          spawn(fn ->
            Process.sleep(delay)
            send(destination, message)
          end)
        end
    end

    :ok
  end

  # Two independent crash triggers, both planned by run/6 and seeded into
  # this process's own dictionary before it started (Peer.Faults):
  #   :crash_at (a deadline, not a timer) crashes the node the next time it
  #     attempts a send at or after that elapsed time. A single node's
  #     whole fan-out to a group normally completes within one monotonic
  #     millisecond, so this can only produce an all-or-nothing outcome per
  #     multicast-like call, never "reached some peers but not others".
  #   :crash_after_sends crashes the node right after its Nth send_m call
  #     (counting every send this node ever attempts, in order), which is
  #     deterministic and can land mid fan-out, e.g. to demonstrate a
  #     sender failing partway through a single multicast.
  defp maybe_crash do
    sends_so_far = Process.get(:send_count, 0)
    Process.put(:send_count, sends_so_far + 1)

    if Process.get(:crash_after_sends) == sends_so_far do
      crash()
    else
      maybe_crash_by_deadline()
    end
  end

  defp maybe_crash_by_deadline do
    case Process.get(:crash_at) do
      nil ->
        :ok

      crash_at ->
        start_time = Application.fetch_env!(:elixir_library, :experiment_start)
        elapsed = System.monotonic_time(:millisecond) - start_time

        if elapsed >= crash_at, do: crash()
    end
  end

  defp crash do
    IO.puts("node-#{Process.get(:node_id)} CRASHES")
    exit(:crashed)
  end

  # run/6 seeds each node's own :loss_rate (an integer percentage, 0-100)
  # into its process dictionary before it starts, same as the crash
  # conditions above. A message that survives this roll is still delayed
  # and sent exactly as before; one that doesn't is simply never sent, the
  # same way a message to an already-crashed destination isn't. The roll
  # is reproducible from the experiment's shared coordinate seed (like
  # coordinate/1 below), so a --seed rerun drops the same messages.
  defp drop? do
    case Process.get(:loss_rate, 0) do
      0 ->
        false

      loss_rate ->
        seed = Application.fetch_env!(:elixir_library, :coordinate_seed)
        attempt = Process.get(:send_count, 0)
        :rand.seed(:exsss, {seed, Process.get(:node_id), attempt})
        :rand.uniform(100) <= loss_rate
    end
  end

  defp log_drop(destination) do
    case node_id(destination) do
      {:ok, destination_id} ->
        IO.puts("node-#{Process.get(:node_id)} DROPS a message to node-#{destination_id}")

      :error ->
        :ok
    end
  end

  # Returns nil (instead of raising) if either process has already died by
  # the time its process dictionary is read, rather than crashing the
  # sender's own send_m/2 call over a race that isn't its fault.
  defp latency(sender, destination) do
    with {:ok, sender_id} <- node_id(sender),
         {:ok, destination_id} <- node_id(destination) do
      {x1, y1} = coordinate(sender_id)
      {x2, y2} = coordinate(destination_id)

      round(:math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2)))
    else
      :error -> nil
    end
  end

  @doc """
  The synthetic 2-D coordinate `node_id` sits at, inside a
  `coordinate_space × coordinate_space` square. Deterministic from
  `node_id` plus the `:coordinate_seed`/`:coordinate_space` values `run/6`
  writes into the `:elixir_library` application environment before any
  peer starts, so any node can recompute any other node's coordinate on
  its own — no coordination between nodes is needed to agree on distances.

  Exposed publicly (it was a private function in `LecturesCode`)
  specifically so the latency math is unit-testable directly —
  `round(euclidean(coordinate(a), coordinate(b)))` — without needing two
  live processes (`DESIGN.md` §10).
  """
  @spec coordinate(node_id :: pos_integer()) :: {float(), float()}
  def coordinate(node_id) do
    seed = Application.fetch_env!(:elixir_library, :coordinate_seed)
    space_size = Application.get_env(:elixir_library, :coordinate_space, 100)

    :rand.seed(:exsss, {seed, node_id, 0})
    {:rand.uniform() * space_size, :rand.uniform() * space_size}
  end

  # Each node's core and driver process both stash their logical node id in
  # their own process dictionary at spawn time (run/6), so this works
  # uniformly for either one without depending on registered-name parsing
  # (which would break once a node is more than one process, e.g. the
  # driver's "node-<id>-driver" registration).
  defp node_id(pid) do
    case Process.info(pid, :dictionary) do
      {:dictionary, dict} -> {:ok, Keyword.fetch!(dict, :node_id)}
      nil -> :error
    end
  end
end
