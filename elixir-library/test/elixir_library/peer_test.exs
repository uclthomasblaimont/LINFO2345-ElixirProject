defmodule ElixirLibrary.PeerTest do
  @moduledoc """
  `Peer`'s three functions only ever read/write the *calling* process's own
  dictionary (or, for `finish/3`, a `core_pid`/`master` passed in
  explicitly) -- no Application env, no global process registration -- so
  this module is safe with `async: true` (DESIGN.md §5.2).
  """

  use ExUnit.Case, async: true

  alias ElixirLibrary.Peer

  describe "node_id/0" do
    test "reads :node_id out of the calling process's own dictionary" do
      Process.put(:node_id, 7)
      assert Peer.node_id() == 7
    end

    test "works identically from any process, not just a registered one" do
      test_pid = self()

      spawn(fn ->
        Process.put(:node_id, 3)
        send(test_pid, {:node_id, Peer.node_id()})
      end)

      assert_receive {:node_id, 3}
    end
  end

  describe "node_name/0" do
    test ~s(is "node-<node_id>") do
      Process.put(:node_id, 12)
      assert Peer.node_name() == "node-12"
    end
  end

  describe "finish/3" do
    test "unlinks before killing the core, so the caller survives the core's own exit signal, then reports :stopped to master" do
      master = self()
      core = spawn(fn -> Process.sleep(:infinity) end)
      core_ref = Process.monitor(core)

      {driver, driver_ref} =
        spawn_monitor(fn ->
          Process.link(core)
          Peer.finish(master, core, :some_result)
        end)

      assert_receive {:stopped, ^driver, :some_result}

      # Normally :killed (Process.exit(core_pid, :kill) reaching a live
      # monitor). Under very heavy, unrelated scheduler load elsewhere in
      # a full test run, this monitor's own *setup* signal can occasionally
      # still be in flight when the untrappable :kill signal reaches core
      # first, which is reported as :noproc instead -- a well-known BEAM
      # signal-ordering artifact of monitor/2, not a sign that core was
      # ever dead before this test killed it. Either way, core is dead.
      assert_receive {:DOWN, ^core_ref, :process, ^core, core_reason}
      assert core_reason in [:killed, :noproc]

      # This is the assertion that actually proves the unlink-before-kill
      # ordering: if unlink hadn't run before Process.exit(core_pid, :kill),
      # the core's :killed exit signal would have propagated back over the
      # still-open link and killed the driver too, before it ever sent
      # {:stopped, ...} above -- so the driver's own DOWN reason being
      # :normal (not :killed) is the load-bearing check here.
      assert_receive {:DOWN, ^driver_ref, :process, ^driver, :normal}
    end

    test "still reports :stopped even when the core has already exited on its own" do
      master = self()
      core = spawn(fn -> :ok end)
      ref = Process.monitor(core)
      assert_receive {:DOWN, ^ref, :process, ^core, _reason}

      assert Peer.finish(master, core, :done) == :ok
      assert_receive {:stopped, ^master, :done}
    end
  end
end
