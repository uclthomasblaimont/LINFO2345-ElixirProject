defmodule ElixirLibrary.ExperimentController do
  @moduledoc """
  Generic orchestration for experiments that spawn a fixed set of named
  peers (`node-1`, `node-2`, ...), give them synthetic network coordinates
  via `ElixirLibrary.DistributionEmulator`, and optionally plan process
  crashes and message loss among them. A student's own "master" module
  calls `run/6` with its own per-peer core/driver functions and work
  command, and gets back whatever each peer reported when it stopped, plus
  how many crashed. This module knows nothing about what the peers
  actually do — see `DESIGN.md` §4.1 for why that boundary is a closure
  contract rather than a `behaviour`.

  Each logical node is **two linked processes**: a "core" (registered as
  `node-<id>`) that runs the student's own protocol loop and never talks
  to the master, and a "driver" (registered as `node-<id>-driver`) that
  handles the master's `{:start, ...}`/work-command/`{:stop, ...}`
  messages and reports the core's result. They're linked so that either
  one crashing — whether from a planned `DistributionEmulator` crash or a
  real bug — tears the other down too, correctly modeling "this node is
  down" for both sending and receiving with a single fact instead of two
  independent ones (`DESIGN.md` §5).
  """

  alias ElixirLibrary.Peer.Faults

  @default_space_size 100

  @doc """
  Spawns `number_of_nodes` linked core/driver peer pairs, runs the
  library's own start/work/stop handshake with every driver (`DESIGN.md`
  §6.1), and returns `{results, crashed}` once every driver is accounted
  for.

    * `core_fun` is called as `core_fun.()` inside each freshly registered
      core process, after any crash/loss condition has been seeded for it.
      It should run forever (or until killed), handling only the
      student's own protocol messages — never anything from this module.
    * `driver_fun` is called as `driver_fun.(master, core_pid)` inside
      each freshly registered driver process, after `{:start, master}`
      arrives. It must `send(master, {:started, self()})`, eventually
      receive the work command this call produces, and reply
      `send(master, {:stopped, self(), result})` before terminating
      normally — typically via `ElixirLibrary.Peer.finish/3`.
    * `work_command_fun` is called once, as `work_command_fun.(core_pids)`,
      after every driver has acknowledged `{:started, pid}`. `core_pids`
      is the list of every peer's core pid, in `node-1`..`node-N` order
      (`DESIGN.md` §3), so the returned command can embed the full
      membership list for protocol addressing. The result is sent verbatim
      to every driver.
    * `running_time` is how many milliseconds to let peers work before
      every driver is sent `{:stop, master}`.
    * `opts`: `:seed` (default: random, printed at startup), `:space_size`
      (default `#{@default_space_size}`), `:crash_count` (default `0`),
      `:crash_start` (default `0`), `:crash_end` (default `running_time`),
      `:crash_node`, `:crash_after_sends`, `:loss_rate` (default `0`),
      `:loss_node`, `:loss_node_rate` — see `DESIGN.md` §4.3/§9.

  Raises `ArgumentError` if `opts[:crash_node]`/`opts[:loss_node]` is
  outside `1..number_of_nodes`, if `opts[:loss_rate]`/
  `opts[:loss_node_rate]` is outside `0..100`, or if exactly one of
  `opts[:crash_node]`/`opts[:crash_after_sends]` is given without the
  other — a student's typo should fail loudly at experiment setup, not
  surface later as a silently wrong run (`DESIGN.md` §4.4).

  Returns `{results, crashed}`: `results` is `%{pid => result}` for every
  driver that replied `{:stopped, pid, result}` before terminating
  normally; `crashed` is how many drivers terminated without ever
  replying (whether from a planned crash, a core crash propagated via the
  link, or otherwise). A crash can never be mistaken for a hang: every
  driver is monitored (never a core — a core's fate is entirely determined
  by its link to its own driver), so `run/6` always returns once
  `running_time` has elapsed and every driver has been accounted for.

  **Not safe to call concurrently within one VM**: `run/6` writes
  `:coordinate_seed`/`:coordinate_space`/`:experiment_start` into the
  (VM-global) `:elixir_library` application environment, and registers
  global process names (`:"node-<id>"`, `:"node-<id>-driver"`) — two
  `run/6` calls live at once would clobber each other's coordinates and
  fail registration outright (`DESIGN.md` §10).
  """
  @spec run(
          number_of_nodes :: pos_integer(),
          core_fun :: (-> any()),
          driver_fun :: (pid(), pid() -> any()),
          work_command_fun :: ([pid()] -> term()),
          running_time :: non_neg_integer(),
          opts :: keyword()
        ) :: {results :: %{pid() => term()}, crashed :: non_neg_integer()}
  def run(number_of_nodes, core_fun, driver_fun, work_command_fun, running_time, opts \\ []) do
    seed = Keyword.get(opts, :seed) || :rand.uniform(1_000_000_000)
    space_size = Keyword.get(opts, :space_size, @default_space_size)
    crash_count = Keyword.get(opts, :crash_count, 0)
    crash_start = Keyword.get(opts, :crash_start, 0)
    crash_end = Keyword.get(opts, :crash_end, running_time)
    crash_node = Keyword.get(opts, :crash_node)
    crash_after_sends = Keyword.get(opts, :crash_after_sends)
    loss_rate = Keyword.get(opts, :loss_rate, 0)
    loss_node = Keyword.get(opts, :loss_node)
    loss_node_rate = Keyword.get(opts, :loss_node_rate)

    if crash_node != nil and (crash_node < 1 or crash_node > number_of_nodes) do
      raise ArgumentError,
            "crash_node (#{crash_node}) must be between 1 and number_of_nodes (#{number_of_nodes})"
    end

    if (crash_node != nil and crash_after_sends == nil) or
         (crash_node == nil and crash_after_sends != nil) do
      raise ArgumentError,
            "crash_node and crash_after_sends must be given together (got crash_node: #{inspect(crash_node)}, crash_after_sends: #{inspect(crash_after_sends)})"
    end

    if loss_rate < 0 or loss_rate > 100 do
      raise ArgumentError, "loss_rate (#{loss_rate}) must be between 0 and 100"
    end

    if loss_node != nil and (loss_node < 1 or loss_node > number_of_nodes) do
      raise ArgumentError,
            "loss_node (#{loss_node}) must be between 1 and number_of_nodes (#{number_of_nodes})"
    end

    if loss_node_rate != nil and (loss_node_rate < 0 or loss_node_rate > 100) do
      raise ArgumentError, "loss_node_rate (#{loss_node_rate}) must be between 0 and 100"
    end

    master = self()

    Application.put_env(:elixir_library, :coordinate_seed, seed)
    Application.put_env(:elixir_library, :coordinate_space, space_size)
    Application.put_env(:elixir_library, :experiment_start, System.monotonic_time(:millisecond))
    IO.puts("Using coordinate seed: #{seed}")

    crash_plan = plan_crashes(seed, number_of_nodes, crash_count, crash_start, crash_end)
    print_crash_plan(crash_plan)
    print_targeted_crash(crash_node, crash_after_sends)
    print_loss_rates(loss_rate, loss_node, loss_node_rate)

    pairs =
      for id <- 1..number_of_nodes do
        faults =
          node_faults(
            id,
            crash_plan,
            crash_node,
            crash_after_sends,
            loss_rate,
            loss_node,
            loss_node_rate
          )

        # Only the driver is monitored by the master: the core's lifecycle
        # is entirely handled by its link to its own driver (crash
        # propagation) and that driver's explicit kill on a clean stop, so
        # the master only ever needs to hear about the driver.
        core_pid = spawn(fn -> core_peer(id, core_fun, faults) end)

        {driver_pid, _ref} =
          spawn_monitor(fn -> driver_peer(id, core_pid, driver_fun, faults) end)

        {core_pid, driver_pid}
      end

    core_pids = Enum.map(pairs, &elem(&1, 0))
    driver_pids = Enum.map(pairs, &elem(&1, 1))

    for driver <- driver_pids, do: send(driver, {:start, master})
    wait_for_start(number_of_nodes)

    command = work_command_fun.(core_pids)
    for driver <- driver_pids, do: send(driver, command)

    IO.puts("Running for up to #{running_time} ms...")
    killer=spawn(fn ->
      Process.sleep(running_time)
      IO.puts("Time's up, stopping all peers...")
      for driver <- driver_pids, do: send(driver, {:stop, master})
    end)

    wait_for_peers(number_of_nodes, %{}, 0, killer)
  end

  @doc """
  Decides, in advance, which nodes crash and at what elapsed-time deadline
  (ms) — the one genuinely seed-deterministic piece of `run/6`'s
  orchestration, pulled out and made public specifically so it's
  unit-testable without spawning anything (`DESIGN.md` §4.2/§10): the same
  `{seed, number_of_nodes, crash_count, crash_start, crash_end}` always
  produces the same `%{node_id => crash_at}` out.

  `run/6` calls this internally and seeds each chosen node's `:crash_at`
  into both its core's and driver's process dictionary, identically
  (`ElixirLibrary.Peer.Faults`) — crashing is a property of the node, not
  of whichever of its two processes happens to be sending when the
  deadline is reached.

  Raises `ArgumentError` if `crash_count` exceeds `number_of_nodes`.
  """
  @spec plan_crashes(
          seed :: integer(),
          number_of_nodes :: pos_integer(),
          crash_count :: non_neg_integer(),
          crash_start :: non_neg_integer(),
          crash_end :: non_neg_integer()
        ) :: %{pos_integer() => non_neg_integer()}
  def plan_crashes(_seed, _number_of_nodes, 0, _crash_start, _crash_end), do: %{}

  def plan_crashes(seed, number_of_nodes, crash_count, crash_start, crash_end) do
    if crash_count > number_of_nodes do
      raise ArgumentError,
            "crash_count (#{crash_count}) cannot exceed number_of_nodes (#{number_of_nodes})"
    end

    # Node ids start at 1, so {seed, 0, 1} can't collide with
    # DistributionEmulator's per-node coordinate seed {seed, node_id, 0}.
    :rand.seed(:exsss, {seed, 0, 1})
    span = crash_end - crash_start + 1

    for id <- Enum.take_random(1..number_of_nodes, crash_count), into: %{} do
      {id, crash_start + :rand.uniform(span) - 1}
    end
  end

  defp print_crash_plan(crash_plan) when map_size(crash_plan) == 0, do: :ok

  defp print_crash_plan(crash_plan) do
    plan =
      crash_plan
      |> Enum.sort()
      |> Enum.map(fn {id, crash_at} -> "node-#{id} crashes at #{crash_at} ms" end)
      |> Enum.join(", ")

    IO.puts("Crash plan: #{plan}")
  end

  defp print_targeted_crash(nil, _crash_after_sends), do: :ok

  defp print_targeted_crash(crash_node, crash_after_sends) do
    IO.puts("Crash plan: node-#{crash_node} crashes right after its #{crash_after_sends}th send")
  end

  defp print_loss_rates(0, nil, _loss_node_rate), do: :ok

  defp print_loss_rates(loss_rate, nil, _loss_node_rate) do
    IO.puts("Loss rate: #{loss_rate}% for every node")
  end

  defp print_loss_rates(loss_rate, loss_node, loss_node_rate) do
    IO.puts(
      "Loss rate: #{loss_rate}% for every node except node-#{loss_node} at #{loss_node_rate}%"
    )
  end

  # Bundles the per-node fault conditions DistributionEmulator.send_m/2
  # reads out of a process's own dictionary, computed once per id. crash_at
  # and loss_rate are seeded identically into both of a node's processes
  # (crashing or dropping messages is a property of the node, not of
  # whichever of its two processes happens to call send_m); crash_after_sends
  # stays driver-only, since only a driver ever *originates* the work
  # command's sends (see ElixirLibrary.Peer.Faults).
  defp node_faults(
         id,
         crash_plan,
         crash_node,
         crash_after_sends,
         loss_rate,
         loss_node,
         loss_node_rate
       ) do
    %Faults{
      crash_at: Map.get(crash_plan, id),
      crash_after_sends: if(id == crash_node, do: crash_after_sends),
      loss_rate: if(id == loss_node, do: loss_node_rate, else: loss_rate)
    }
  end

  defp core_peer(id, core_fun, faults) do
    Process.register(self(), :"node-#{id}")
    Process.put(:node_id, id)
    if faults.crash_at, do: Process.put(:crash_at, faults.crash_at)
    Process.put(:loss_rate, faults.loss_rate)
    core_fun.()
  end

  defp driver_peer(id, core_pid, driver_fun, faults) do
    Process.register(self(), :"node-#{id}-driver")
    Process.put(:node_id, id)
    Process.link(core_pid)
    if faults.crash_at, do: Process.put(:crash_at, faults.crash_at)
    if faults.crash_after_sends, do: Process.put(:crash_after_sends, faults.crash_after_sends)
    Process.put(:loss_rate, faults.loss_rate)

    receive do
      {:start, master} -> driver_fun.(master, core_pid)
    end
  end

  defp wait_for_start(0), do: :ok

  defp wait_for_start(remaining) do
    receive do
      {:started, _peer} -> wait_for_start(remaining - 1)
    end
  end

  # Every driver eventually raises exactly one :DOWN, whether it finished
  # normally or crashed (directly, or via the link when its core crashed
  # first), so :DOWN (not :stopped) drives the countdown. :stopped only
  # records the result for drivers that finish normally; a driver that
  # never sends it crashed before replying.
  defp wait_for_peers(0, results, crashed, killer) do
    Process.exit(killer, :kill)
    {results, crashed}
  end

  defp wait_for_peers(remaining, results, crashed, killer) do
    receive do
      {:stopped, peer, result} ->
        wait_for_peers(remaining, Map.put(results, peer, result), crashed, killer)

      {:DOWN, _ref, :process, pid, _reason} ->
        if Map.has_key?(results, pid) do
          wait_for_peers(remaining - 1, results, crashed, killer)
        else
          wait_for_peers(remaining - 1, results, crashed + 1, killer)
        end
    end
  end
end
