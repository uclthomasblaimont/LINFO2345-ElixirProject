defmodule Examples.Ring.Driver do
  @moduledoc """
  The "driver" half of the ring example: a `driver_fun` (`DESIGN.md`
  §4.1) passed to `ElixirLibrary.ExperimentController.run/6`, ported from
  `LecturesCode/00-Template/ring_driver.ex`'s `RingDriver.driver/2` onto
  the real `ElixirLibrary` API. It handles only the library's own
  start/work/stop control messages (`DESIGN.md` §6.1) and the one-time
  wiring the ring's core needs — never the ring's own `{:ring, token}`
  traffic, which stays entirely inside `Examples.Ring.Core`.
  """

  alias ElixirLibrary.Peer

  def driver(master, core_pid) do
    send(master, {:started, self()})

    receive do
      {:ring_go, core_pids} ->
        # Just wiring: which core to forward to, and who to tell when this
        # node's part is done. The driver doesn't originate anything
        # itself — node-1's core does that once it gets this (see
        # Examples.Ring.Core.core_loop/0), the same as every other node's
        # core forwards once it gets a token.
        #
        # `core_pids` arrives here (not in the core) because `core_fun` in
        # `ExperimentController.run/6` is called with no arguments — only
        # `driver_fun` ever sees the peer list, so a core that needs it
        # (to know its own next hop) has to be told, once, by its own
        # driver.
        next_pid = next_hop_pid(core_pids)
        send(core_pid, {:next_hop, next_pid, self()})
    end

    # Every other worked protocol's driver only ever waits for
    # {:stop, master} here: the experiment's own clock decides when a peer
    # is done. The ring can't do that — a relay is finished the instant it
    # has forwarded, and node-1 is finished once its token comes back, both
    # normally well before running_time elapses — so this races whichever
    # of the two comes first: the core saying its own job is done, or the
    # master saying time is up regardless. This is exactly the deviation
    # from the library's "happy path" that DESIGN.md §6.2 documents as
    # legal: driver_fun owns its own receive, so it can add a
    # protocol-specific early-exit clause alongside {:stop, master}, as
    # long as it still calls Peer.finish/3 exactly once either way. That
    # race is also what keeps a broken ring (a dropped message, a crashed
    # relay) from hanging forever: if the token never comes back,
    # {:stop, master} eventually wins instead.
    receive do
      :done -> :ok
      {:stop, ^master} -> :ok
    end

    # Peer.finish/3 replaces hand-rolling unlink/kill/send here: it
    # unlinks core_pid before killing it (killing a still-linked core
    # would deliver an exit signal back over that same link and take this
    # driver down before it ever reports), then reports {:stopped, ...}.
    # The ring has nothing to count, so it always reports :ok — unlike,
    # say, a multicast driver that reads a delivered count out of its
    # core's process dictionary first.
    Peer.finish(master, core_pid, :ok)
  end

  defp next_hop_pid(core_pids) do
    count = length(core_pids)
    next_id = rem(Peer.node_id(), count) + 1
    Enum.at(core_pids, next_id - 1)
  end
end

defmodule Examples.Ring.Master do
  @moduledoc """
  Wires `Examples.Ring.Core`/`Examples.Ring.Driver` into
  `ElixirLibrary.ExperimentController.run/6`, ported from
  `LecturesCode/00-Template/ring_driver.ex`'s `RingMaster.start/...`.
  Kept in this file alongside `Examples.Ring.Driver`, the same way the
  original `RingMaster` lived in `ring_driver.ex` rather than its own
  file — small enough not to need one.

  Unlike `RingMaster.start/11`'s long positional-argument list (one
  parameter per `run/6` opt, each with its own default), `start/2` here
  just forwards a keyword list straight to `run/6`'s own `opts` (`DESIGN.md`
  §4.3) — one fewer thing to keep in sync by hand as `opts` gains or loses
  keys, and it reads the same way `run/6` itself is documented.
  """

  alias ElixirLibrary.ExperimentController

  # A protocol whose work can legitimately take longer needs a bigger
  # running_time; 2s matches LecturesCode's own RingMaster/TemplateMaster
  # default and is comfortably enough for a handful of peers at the
  # default space_size (see examples/ring/run.exs for what pushes past it).
  @running_time 2_000

  @spec start(number_of_nodes :: pos_integer(), opts :: keyword()) ::
          {results :: %{pid() => term()}, crashed :: non_neg_integer()}
  def start(number_of_nodes \\ 5, opts \\ []) do
    {results, crashed} =
      ExperimentController.run(
        number_of_nodes,
        &Examples.Ring.Core.core_loop/0,
        &Examples.Ring.Driver.driver/2,
        fn core_pids -> {:ring_go, core_pids} end,
        @running_time,
        opts
      )

    IO.puts("Results: #{inspect(results)} (#{crashed} client(s) crashed)")
    {results, crashed}
  end
end
