defmodule Blockchain.Driver do
  alias Blockchain.Client
  alias ElixirLibrary.Peer

  # Délai max de 2sec pr récup l'état final du core (!! Fauck check avec ExperimentController!!)
  @final_timeout 2000


  def driver(master, core_pid) do
    send(master, {:started, self()})



    receive do
      {:blockchain_go, core_pids, config} ->
        # Build the initial state to send to the core process

        me = Peer.node_id()
        byzantine? = me in Map.get(config, :byzantine, []) # if not byzantine node then we have honest nodes else the node is a byzantine "node"
        init =
          config
          |> Map.take([
            :genesis,
            :target,
            :max_size,
            :fanout,
            :htl_init,
            :ae_interval,
            :mining_delay,
            :time_attack, # the attacker mines honestly before the time_attack. He contributes to the longest chain with the others .
            :attack_mode, # basic or fork
            :attack_depth, # number of confirmations before the publication
            :attack_start, # when the attack starts
            :max_lag # when the attacker gives up the attack
          ])
          |> Map.put(:peers, core_pids)

        # add the pub and priv key for the attacker , the mining delay and the attack delay
        init = if byzantine?, do: init |>  Map.put(:attacker_keys, config.keys[me]) |> Map.put(:mining_delay , Map.get(config, :attacker_delay, init.mining_delay)), else: init

        send(core_pid, {:init, init})
        # Start mining immediately after initialization
        send(core_pid, :start_mining)

        client =
           if byzantine?, do: nil ,else: # if byzantine , no client gonna be launch because we set a byzantine "node"
          Client.start_link(core_pid, config.keys[Peer.node_id()], config.addresses,
            interval: config.tx_interval
          )

        collect(master, core_pid, client)
    end
  end

  defp collect(master, core_pid, client) do
    receive do
      {:stop, ^master} ->
        if client, do: Client.stop(client)

        # Stop mining bf requesting final state
        send(core_pid, :stop_mining)

        result = final_state(core_pid)

        print_final(result)

        Peer.finish(master, core_pid, result)
    end
  end

  defp balance(%{balance: b}), do: b
  defp balance(b), do: b

  defp short(hash) when is_binary(hash),
    do: hash |> Base.encode16(case: :lower) |> binary_part(0, 8)

  defp short(other), do: inspect(other)

  defp final_state(core_pid) do
    send(core_pid, {:get_final, self()})

    receive do
      {:final, result} -> Map.put(result, :node, Peer.node_name())
    after
      @final_timeout -> :no_answer
    end
  end

  # Statement §3.4: each node prints its main-chain height, the hash of its
  # last block, and the balance of every account.
  defp print_final(:no_answer) do
    IO.puts("#{prefix()} no final state (core did not answer)")
  end

  defp print_final(result) do
    balances =
      result
      |> Map.get(:balances, %{})
      |> Enum.sort()
      |> Enum.map(fn {address, account} -> "#{short(address)}=#{balance(account)}" end)
      |> Enum.join(", ")

    IO.puts(
      "#{prefix()} final height #{result.height}, last block #{short(result.tip)}, " <>
        "balances [#{balances}]"
    )
  end

  # "[1532 ms] node-3:", the log format of the statement (§5)
  defp prefix do
    start = Application.get_env(:elixir_library, :experiment_start)
    elapsed = if start, do: System.monotonic_time(:millisecond) - start, else: 0
    "[#{elapsed} ms] #{Peer.node_name()}:"
  end
end
