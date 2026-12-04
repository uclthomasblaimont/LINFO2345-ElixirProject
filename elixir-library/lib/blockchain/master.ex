defmodule Blockchain.Master do


  alias ElixirLibrary.Crypto
  alias ElixirLibrary.ExperimentController
  alias Blockchain.Block
  alias Blockchain.Transaction


  @running_time  10000

  @defaults %{ init_balance: 100 ,
               max_size: 10 ,
               difficulty: 8 ,
               hash_delay: 5,
               tx_interval: 200,
               ae_period: 500,
               fanout: 3,
               htl: 3
  }




  def start( number_of_nodes \\ 5 , opts \\ []  , params \\ %{}) do

    config = build_config(number_of_nodes, Map.merge(params,@defaults))

    {results, crashed} =
      ExperimentController.run(
        number_of_nodes,
        &Blockchain.Core.core_loop/0,
        &Blockchain.Driver.driver/2,
        fn core_pids -> {:blockchain_go, core_pids , config} end,
        @running_time,
        opts
      )
  end


  def build_config(number_of_nodes,params) do

    keys = Map.new(1..number_of_nodes , fn i -> {i , Crypto.generate_keypair()} end)
    addresses = for i <- 1..number_of_nodes do
      {pub,_priv} = keys[i]
      Transaction.address(pub)
    end

    Map.merge(params, %{keys: keys, addresses: addresses})


  end




end
