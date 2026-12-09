defmodule Blockchain.Master do
  alias ElixirLibrary.Crypto
  alias ElixirLibrary.ExperimentController

  alias Blockchain.Block
  alias Blockchain.Transaction
  alias Blockchain.WorldState

  @defaults %{
    init_balance: 100,
    max_size: 10,
    difficulty: 8,
    hash_delay: 5,
    tx_interval: 200,
    ae_period: 500,
    fanout: 3,
    htl: 3,
    running_time: 10_000,
    byzantine: [], # the node byzantine
    time_attack: 500
  }

  def start(number_of_nodes \\ 5, opts \\ [], params \\ %{}) do
    config = build_config(number_of_nodes, Map.merge(@defaults, params))

    {results, crashed} =
      ExperimentController.run(
        number_of_nodes,
        &Blockchain.Core.core_loop/0,
        &Blockchain.Driver.driver/2,
        fn core_pids -> {:blockchain_go, core_pids, config} end,
        config.running_time,
        opts
      )

    # Print the results
    IO.puts("Results: #{map_size(results)} reported, #{crashed} crashed")

    {results, crashed}
  end

  def build_config(number_of_nodes, params) do
    keys = Map.new(1..number_of_nodes, fn i -> {i, Crypto.generate_keypair()} end)

    addresses =
      for i <- 1..number_of_nodes do
        {pub, _priv} = keys[i]
        Transaction.address(pub)
      end

    # Build the configuration map with the provided params and generated keys/addresses
    Map.merge(params, %{
      keys: keys,
      addresses: addresses,
      genesis: WorldState.new(addresses, params.init_balance),
      target: Block.target(params.difficulty),
      mining_delay: params.hash_delay,
      ae_interval: params.ae_period,
      htl_init: params.htl
    })
  end
end
