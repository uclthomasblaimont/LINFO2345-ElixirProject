defmodule ElixirLibrary.DistributionEmulatorTest do
  @moduledoc """
  `coordinate/1` and the crash/loss checks inside `send_m/2` all read
  `:coordinate_seed`/`:coordinate_space` out of the (VM-global)
  `:elixir_library` application environment (DESIGN.md §5.2/§10), so every
  test in this module sets that environment explicitly before use, and the
  whole module runs `async: false` (CLAUDE_devops.md's rule about global
  state under parallel tests) even though a couple of individual tests
  wouldn't strictly need it on their own — keeping one async setting per
  file is simpler than splitting, and safer against this module quietly
  gaining an unsafe `async: true` test later.

  Expected values below were captured by calling the real, already-ported
  `coordinate/1`/`plan_crashes/5` (and, for the loss roll, the exact
  `:rand.seed(:exsss, {seed, node_id, attempt})` formula documented in this
  module's own moduledoc and in `LecturesCode/Utils/distribution_emulator.ex`)
  with fixed inputs, then pinned here as regression checks per DESIGN.md
  §10's "deterministic from a seed" tier.
  """

  use ExUnit.Case, async: false

  alias ElixirLibrary.DistributionEmulator

  # Forwards every message this process receives back to `test_pid`,
  # tagged, so a test can observe whether send_m/2 actually delivered.
  defp loop_relay(test_pid) do
    receive do
      msg -> send(test_pid, {:relayed, msg})
    end

    loop_relay(test_pid)
  end

  # Spawns a relay process with :node_id already set in its own dictionary,
  # and blocks until it confirms that -- send_m/2 reads a destination's
  # :node_id via Process.info(pid, :dictionary) from whatever process
  # happens to be scheduled, so a caller that used the raw pid right after
  # spawn/1 would otherwise race the new process's very first instruction.
  defp spawn_destination(test_pid, node_id) do
    parent = self()

    pid =
      spawn(fn ->
        Process.put(:node_id, node_id)
        send(parent, {:destination_ready, self()})
        loop_relay(test_pid)
      end)

    assert_receive {:destination_ready, ^pid}
    pid
  end

  describe "coordinate/1 (deterministic from seed)" do
    setup do
      Application.put_env(:elixir_library, :coordinate_seed, 42)
      Application.put_env(:elixir_library, :coordinate_space, 100)
      :ok
    end

    test "pins the exact coordinate for a fixed seed/space/node_id (regression check on the :rand.seed(:exsss, {seed, node_id, 0}) derivation)" do
      assert DistributionEmulator.coordinate(1) == {12.081973840039307, 93.65897153546058}
      assert DistributionEmulator.coordinate(2) == {85.42356561324672, 55.756759004592695}
    end

    test "same seed/space/node_id always yields the same coordinate" do
      first = DistributionEmulator.coordinate(3)
      second = DistributionEmulator.coordinate(3)
      assert first == second
      assert first == {28.75965144396213, 59.90929628272434}
    end

    test "different node ids at the same seed get different coordinates" do
      refute DistributionEmulator.coordinate(1) == DistributionEmulator.coordinate(4)
    end

    test "coordinate_space scales the coordinate range" do
      Application.put_env(:elixir_library, :coordinate_space, 50)
      assert DistributionEmulator.coordinate(1) == {6.0409869200196535, 46.82948576773029}
    end
  end

  describe "latency math (round(euclidean(coordinate(a), coordinate(b))))" do
    setup do
      Application.put_env(:elixir_library, :coordinate_seed, 42)
      Application.put_env(:elixir_library, :coordinate_space, 100)
      :ok
    end

    defp latency(a, b) do
      {x1, y1} = DistributionEmulator.coordinate(a)
      {x2, y2} = DistributionEmulator.coordinate(b)
      round(:math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2)))
    end

    test "pins an exact latency value for a known coordinate pair" do
      assert latency(1, 2) == 83
    end

    test "latency is symmetric" do
      assert latency(1, 3) == latency(3, 1)
    end

    test "a node's latency to itself is zero" do
      assert latency(1, 1) == 0
    end
  end

  describe "send_m/2 loss roll (deterministic from seed/node_id/send_count)" do
    setup do
      Application.put_env(:elixir_library, :coordinate_seed, 42)
      Application.put_env(:elixir_library, :coordinate_space, 100)
      :ok
    end

    test "pins the exact drop/keep decision for a known {seed, node_id, attempt} pair" do
      test_pid = self()
      destination = spawn_destination(test_pid, 2)

      Process.put(:node_id, 1)
      Process.put(:loss_rate, 40)

      # seed 42, node_id 1: attempt 1 (this process's first send_m call)
      # rolls 34 (<= 40, so dropped); attempt 2 rolls 50 (> 40, so kept).
      # Computed directly from the documented
      # :rand.seed(:exsss, {seed, node_id, attempt}) formula.
      DistributionEmulator.send_m(destination, :first)
      refute_receive {:relayed, :first}, 200

      DistributionEmulator.send_m(destination, :second)
      assert_receive {:relayed, :second}, 500
    end

    test "loss_rate 0 never drops, regardless of the roll" do
      test_pid = self()
      destination = spawn_destination(test_pid, 2)

      Process.put(:node_id, 5)
      Process.put(:loss_rate, 0)

      DistributionEmulator.send_m(destination, :always_kept)
      assert_receive {:relayed, :always_kept}, 500
    end

    test "loss_rate 100 always drops, regardless of the roll" do
      test_pid = self()
      destination = spawn_destination(test_pid, 2)

      Process.put(:node_id, 6)
      Process.put(:loss_rate, 100)

      DistributionEmulator.send_m(destination, :always_dropped)
      refute_receive {:relayed, :always_dropped}, 300
    end
  end

  describe "crash_after_sends trigger (a send count, not a timer -- exactly reproducible)" do
    setup do
      Application.put_env(:elixir_library, :coordinate_seed, 42)
      Application.put_env(:elixir_library, :coordinate_space, 100)
      :ok
    end

    test "a node crashes right after its Nth send_m call, and never before or after (mirrors LecturesCode/06-Multicast/README.md's worked crash-after-sends example)" do
      test_pid = self()
      destination = spawn_destination(test_pid, 2)

      {sender, ref} =
        spawn_monitor(fn ->
          Process.put(:node_id, 1)
          Process.put(:crash_after_sends, 2)

          for k <- 1..4 do
            send(test_pid, {:before_call, k})
            DistributionEmulator.send_m(destination, k)
            send(test_pid, {:after_call, k})
          end
        end)

      # Calls 1 and 2 complete normally (crash_after_sends counts completed
      # sends, not the call currently in flight).
      assert_receive {:before_call, 1}
      assert_receive {:after_call, 1}
      assert_receive {:before_call, 2}
      assert_receive {:after_call, 2}

      # Call 3 is the one that crashes: it starts (maybe_crash runs first,
      # before latency/delivery) but never completes, and there is no
      # call 4 at all.
      assert_receive {:before_call, 3}
      refute_receive {:after_call, 3}, 200
      refute_receive {:before_call, 4}, 200

      assert_receive {:DOWN, ^ref, :process, ^sender, :crashed}
    end
  end
end
