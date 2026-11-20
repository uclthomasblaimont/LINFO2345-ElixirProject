defmodule ElixirLibrary.ExperimentControllerTest do
  @moduledoc """
  Two things are under test here, with very different determinism
  guarantees (DESIGN.md §10):

    * `plan_crashes/5` is pure (no process, no Application env) and would
      be safe on its own with `async: true`.
    * `run/6` writes `:coordinate_seed`/`:coordinate_space`/
      `:experiment_start` into the (VM-global) `:elixir_library`
      application environment and registers global process names
      (`:"node-<id>"`, `:"node-<id>-driver"`) -- two concurrent `run/6`
      calls in one VM would clobber each other and fail registration
      outright.

  The whole module runs `async: false` so this file keeps one setting
  throughout, rather than splitting `describe` blocks across two modules
  for a difference that doesn't matter at this suite's size.

  All `run/6` tests below use trivial closures (a core that just blocks
  until killed, a driver that acks/waits/reports) so they exercise `run/6`
  itself -- the start/work/stop handshake and result collection -- not any
  actual student protocol, per DESIGN.md §10's "Controller orchestration /
  contract tests" section.
  """

  use ExUnit.Case, async: false

  alias ElixirLibrary.DistributionEmulator
  alias ElixirLibrary.ExperimentController
  alias ElixirLibrary.Peer

  # -- trivial closures shared by the run/6 contract tests below ----------

  defp noop_core_fun, do: fn -> Process.sleep(:infinity) end

  # Acks {:started, ...}, waits for the (opaque) work command, then waits
  # for {:stop, master} before reporting :ok via Peer.finish/3 -- the
  # library's own happy path (DESIGN.md §6.2), with no protocol messages.
  defp finishing_driver_fun do
    fn master, core_pid ->
      send(master, {:started, self()})

      receive do
        _work_command ->
          receive do
            {:stop, ^master} -> Peer.finish(master, core_pid, :ok)
          end
      end
    end
  end

  # Like finishing_driver_fun/0, but the work command is the core_pids list
  # itself, and the driver calls DistributionEmulator.send_m/2 once per
  # peer (including itself) before waiting to stop -- lets the crash/loss
  # trigger tests below actually exercise a real send_m/2 call.
  defp sending_driver_fun do
    fn master, core_pid ->
      send(master, {:started, self()})

      receive do
        core_pids ->
          Enum.each(core_pids, fn pid -> DistributionEmulator.send_m(pid, :ping) end)

          receive do
            {:stop, ^master} -> Peer.finish(master, core_pid, :ok)
          end
      end
    end
  end

  # Same idea as sending_driver_fun/0, but sends `rounds` bursts with a
  # short sleep in between, to give a real :crash_at deadline window
  # (rather than an immediately-elapsed one) more than one chance to fire.
  defp periodic_sending_driver_fun(rounds) do
    fn master, core_pid ->
      send(master, {:started, self()})

      receive do
        core_pids ->
          for _ <- 1..rounds do
            Enum.each(core_pids, fn pid -> DistributionEmulator.send_m(pid, :ping) end)
            Process.sleep(5)
          end

          receive do
            {:stop, ^master} -> Peer.finish(master, core_pid, :ok)
          end
      end
    end
  end

  # Like finishing_driver_fun/0, but reports its own pid as the result --
  # used to check that `results` is genuinely keyed by driver pid (DESIGN.md
  # §4.2/§10), not just sized right.
  defp self_reporting_driver_fun do
    fn master, core_pid ->
      send(master, {:started, self()})

      receive do
        _work_command ->
          receive do
            {:stop, ^master} -> Peer.finish(master, core_pid, self())
          end
      end
    end
  end

  defp noop_work_command_fun, do: fn _core_pids -> :go end
  defp core_pids_work_command_fun, do: fn core_pids -> core_pids end

  # One fixed observer node (`observer_id`) counts, per sender node id, how
  # many :ping messages it actually received; every other node sends
  # `messages_per_sender` pings to the observer and never anything else.
  # Only used by the loss_node/loss_node_rate override tests below, to
  # prove the override actually changes what gets delivered end-to-end
  # through run/6, not just that its range is validated (ArgumentError,
  # covered separately above).
  defp counting_core_fun(observer_id) do
    fn ->
      if Peer.node_id() == observer_id do
        counting_observer_loop()
      else
        Process.sleep(:infinity)
      end
    end
  end

  defp counting_observer_loop do
    receive do
      {:ping, sender_id} ->
        counts = Process.get(:delivered, %{})
        Process.put(:delivered, Map.update(counts, sender_id, 1, &(&1 + 1)))
        counting_observer_loop()
    end
  end

  # Every non-observer driver fans out `messages_per_sender` real sends to
  # the observer's core via DistributionEmulator.send_m/2, so node_faults/6's
  # per-node loss_rate/loss_node_rate roll is actually exercised (not just
  # its opts validation). The observer's own driver reports what its core
  # counted, read out of the core's process dictionary right before killing
  # it -- same pattern as Peer.finish/3's own doc and
  # LecturesCode/06-Multicast/multicast_driver.ex's count_delivered/1. Every
  # other driver just reports :ok.
  defp counting_driver_fun(observer_id, messages_per_sender) do
    fn master, core_pid ->
      send(master, {:started, self()})

      receive do
        core_pids ->
          my_id = Peer.node_id()

          if my_id != observer_id do
            observer_pid = Enum.at(core_pids, observer_id - 1)

            for _ <- 1..messages_per_sender do
              DistributionEmulator.send_m(observer_pid, {:ping, my_id})
            end
          end

          receive do
            {:stop, ^master} ->
              if my_id == observer_id do
                delivered =
                  case Process.info(core_pid, :dictionary) do
                    {:dictionary, dict} -> Keyword.get(dict, :delivered, %{})
                    nil -> %{}
                  end

                Peer.finish(master, core_pid, delivered)
              else
                Peer.finish(master, core_pid, :ok)
              end
          end
      end
    end
  end

  # -- plan_crashes/5 (deterministic from seed) ----------------------------

  describe "plan_crashes/5 (deterministic from seed)" do
    test "pins the exact crash plan for a fixed seed (regression check)" do
      assert ExperimentController.plan_crashes(123, 5, 2, 0, 1000) == %{3 => 965, 4 => 35}
    end

    test "same inputs always produce the same plan" do
      plan1 = ExperimentController.plan_crashes(7, 10, 3, 100, 500)
      plan2 = ExperimentController.plan_crashes(7, 10, 3, 100, 500)
      assert plan1 == plan2
      assert plan1 == %{5 => 121, 7 => 462, 10 => 168}
    end

    test "crash_count 0 always returns an empty map, regardless of seed" do
      assert ExperimentController.plan_crashes(999, 5, 0, 0, 1000) == %{}
      assert ExperimentController.plan_crashes(1, 5, 0, 0, 1000) == %{}
    end

    test "picks exactly crash_count distinct node ids, all within 1..number_of_nodes" do
      plan = ExperimentController.plan_crashes(42, 8, 4, 0, 500)
      assert map_size(plan) == 4
      assert Enum.all?(Map.keys(plan), &(&1 in 1..8))
    end

    test "every crash_at deadline falls within [crash_start, crash_end]" do
      plan = ExperimentController.plan_crashes(42, 8, 4, 100, 600)
      assert Enum.all?(Map.values(plan), &(&1 in 100..600))
    end

    test "raises ArgumentError when crash_count exceeds number_of_nodes" do
      assert_raise ArgumentError, "crash_count (6) cannot exceed number_of_nodes (5)", fn ->
        ExperimentController.plan_crashes(1, 5, 6, 0, 1000)
      end
    end
  end

  # -- run/6 contract: results/crashed, no faults --------------------------

  describe "run/6 contract (results/crashed, no faults)" do
    test "results has one :ok entry per driver, crashed is 0" do
      {results, crashed} =
        ExperimentController.run(
          3,
          noop_core_fun(),
          finishing_driver_fun(),
          noop_work_command_fun(),
          50,
          seed: 1
        )

      assert crashed == 0
      assert map_size(results) == 3
      assert Enum.all?(Map.values(results), &(&1 == :ok))
    end

    test "results is genuinely keyed by driver pid, not just sized right" do
      {results, crashed} =
        ExperimentController.run(
          3,
          noop_core_fun(),
          self_reporting_driver_fun(),
          noop_work_command_fun(),
          50,
          seed: 6
        )

      assert crashed == 0
      assert map_size(results) == 3
      assert Enum.all?(results, fn {driver_pid, result} -> driver_pid == result end)
    end
  end

  # -- run/6 argument validation --------------------------------------------

  describe "run/6 argument validation" do
    test "raises when crash_node is outside 1..number_of_nodes" do
      assert_raise ArgumentError, fn ->
        ExperimentController.run(
          3,
          noop_core_fun(),
          finishing_driver_fun(),
          noop_work_command_fun(),
          10,
          crash_node: 4
        )
      end
    end

    test "raises when loss_rate is outside 0..100" do
      assert_raise ArgumentError, fn ->
        ExperimentController.run(
          3,
          noop_core_fun(),
          finishing_driver_fun(),
          noop_work_command_fun(),
          10,
          loss_rate: 101
        )
      end
    end

    test "raises when loss_node is outside 1..number_of_nodes" do
      assert_raise ArgumentError, fn ->
        ExperimentController.run(
          3,
          noop_core_fun(),
          finishing_driver_fun(),
          noop_work_command_fun(),
          10,
          loss_node: 0
        )
      end
    end

    test "raises when loss_node_rate is outside 0..100" do
      assert_raise ArgumentError, fn ->
        ExperimentController.run(
          3,
          noop_core_fun(),
          finishing_driver_fun(),
          noop_work_command_fun(),
          10,
          loss_node: 1,
          loss_node_rate: -1
        )
      end
    end
  end

  # -- run/6 no-hang guarantee ----------------------------------------------

  describe "run/6 no-hang guarantee" do
    test "always returns once running_time has elapsed and every driver is accounted for" do
      task =
        Task.async(fn ->
          ExperimentController.run(
            2,
            noop_core_fun(),
            finishing_driver_fun(),
            noop_work_command_fun(),
            50,
            seed: 2
          )
        end)

      assert {results, 0} = Task.await(task, 2_000)
      assert map_size(results) == 2
    end
  end

  # -- run/6 fault trigger paths --------------------------------------------

  describe "run/6 fault trigger paths -- crash_after_sends (deterministic count)" do
    test "a targeted node's driver crashes deterministically after its Nth send, others finish normally" do
      {results, crashed} =
        ExperimentController.run(
          3,
          noop_core_fun(),
          sending_driver_fun(),
          core_pids_work_command_fun(),
          50,
          seed: 3,
          crash_node: 1,
          crash_after_sends: 1
        )

      assert crashed == 1
      assert map_size(results) == 2
      assert Enum.all?(Map.values(results), &(&1 == :ok))
    end
  end

  describe "run/6 fault trigger paths -- crash_count / :crash_at deadline" do
    test "a randomly-selected node crashes when its deadline has already elapsed by its first send" do
      # crash_start == crash_end == 0 forces plan_crashes/5's span to a
      # single point (crash_at = 0 for whichever node it picks), and
      # elapsed time from experiment_start can only ever be >= 0 -- so the
      # deadline has unconditionally "already passed" by the chosen node's
      # first send_m/2 call. This sidesteps the real scheduling race
      # DESIGN.md §10 calls out for :crash_at in general, so (unlike the
      # @tag :timing test below) it's safe to assert on precisely.
      {results, crashed} =
        ExperimentController.run(
          4,
          noop_core_fun(),
          sending_driver_fun(),
          core_pids_work_command_fun(),
          50,
          seed: 5,
          crash_count: 1,
          crash_start: 0,
          crash_end: 0
        )

      assert crashed == 1
      assert map_size(results) == 3
      assert Enum.all?(Map.values(results), &(&1 == :ok))
    end

    test "a node with nothing left to send after its deadline never actually crashes" do
      # crash_start == crash_end == 10_000 forces crash_at = 10_000 for
      # whichever node is picked. sending_driver_fun/0 sends immediately
      # after receiving the work command (well under 10s of elapsed time),
      # so the deadline is never reached and the chosen node finishes
      # normally -- the other half of DESIGN.md §5.2/Faults' "a node with
      # nothing left to send after its deadline never actually crashes",
      # mirrored from Faults itself. Still fully deterministic: the only
      # way this could fail is a >10s stall before the first send, which
      # would also blow past every other test's own timeout.
      {results, crashed} =
        ExperimentController.run(
          4,
          noop_core_fun(),
          sending_driver_fun(),
          core_pids_work_command_fun(),
          50,
          seed: 5,
          crash_count: 1,
          crash_start: 10_000,
          crash_end: 10_000
        )

      assert crashed == 0
      assert map_size(results) == 4
      assert Enum.all?(Map.values(results), &(&1 == :ok))
    end

    @tag :timing
    test "with a real crash_start..crash_end window, crashed is bounded by crash_count and run/6 still returns promptly" do
      crash_count = 2
      number_of_nodes = 5

      task =
        Task.async(fn ->
          ExperimentController.run(
            number_of_nodes,
            noop_core_fun(),
            periodic_sending_driver_fun(6),
            core_pids_work_command_fun(),
            80,
            seed: 11,
            crash_count: crash_count,
            crash_start: 0,
            crash_end: 80
          )
        end)

      {results, crashed} = Task.await(task, 5_000)

      assert crashed in 0..crash_count
      assert map_size(results) + crashed == number_of_nodes
      assert Enum.all?(Map.values(results), &(&1 == :ok))
    end
  end

  # -- run/6 fault trigger paths -- loss_node/loss_node_rate override -----

  describe "run/6 fault trigger paths -- loss_node/loss_node_rate override (deterministic via extreme rates)" do
    # node_faults/6 computes `if(id == loss_node, do: loss_node_rate, else:
    # loss_rate)` per node (ExperimentController) -- the "run/6 argument
    # validation" describe block above only covers this option's
    # ArgumentError range checks, never whether the override actually
    # changes delivery. Using 0 and 100 for the two rates keeps every
    # drop/keep decision unconditional (DistributionEmulator's drop?/0 rolls
    # :rand.uniform(100), which can never land outside 1..100), so the
    # expected per-node counts below are exact, not statistical --
    # DESIGN.md §10's "deterministic from a seed" tier, same as the
    # crash_after_sends test above.
    test "loss_node_rate: 0 lets the overridden node through under a 100% blanket loss_rate" do
      {results, crashed} =
        ExperimentController.run(
          4,
          counting_core_fun(1),
          counting_driver_fun(1, 5),
          core_pids_work_command_fun(),
          100,
          seed: 21,
          space_size: 10,
          loss_rate: 100,
          loss_node: 3,
          loss_node_rate: 0
        )

      assert crashed == 0
      observer_result = results |> Map.values() |> Enum.find(&is_map/1)

      # Node 3 (the override) delivers all 5; nodes 2 and 4 (blanket 100%
      # loss) deliver none, so they never even appear as keys.
      assert observer_result == %{3 => 5}
    end

    test "loss_node_rate: 100 drops only the overridden node under a 0% blanket loss_rate" do
      {results, crashed} =
        ExperimentController.run(
          4,
          counting_core_fun(1),
          counting_driver_fun(1, 5),
          core_pids_work_command_fun(),
          100,
          seed: 22,
          space_size: 10,
          loss_rate: 0,
          loss_node: 3,
          loss_node_rate: 100
        )

      assert crashed == 0
      observer_result = results |> Map.values() |> Enum.find(&is_map/1)

      # Node 3 (the override) delivers none; nodes 2 and 4 (blanket 0%
      # loss) deliver all 5 each.
      assert observer_result == %{2 => 5, 4 => 5}
    end
  end
end
