defmodule Multicast.Driver do
  alias ElixirLibrary.Peer

  def driver(master, core_pid) do
    send(master, {:started, self()})

    receive do
      {:multicast_go, core_pids, config} ->
        init = Map.merge(config, %{peers: core_pids, script: Map.get(config.scripts, Peer.node_id(), []), driver: self()})
        send(core_pid, {:init, init})
        collect(master, core_pid, [])
    end
  end

  defp collect(master, core_pid, events) do
    receive do
      {:event, e} -> collect(master, core_pid, [e | events])
      {:stop, ^master} -> Peer.finish(master, core_pid, Enum.reverse(events))
    end
  end
end
