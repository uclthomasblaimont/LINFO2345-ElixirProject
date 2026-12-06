number_of_nodes = 5

opts = [
  seed: 1,
  space_size: 100
]

params = %{
  init_balance: 100,
  difficulty: 6,
  max_size: 10,
  hash_delay: 5,
  tx_interval: 200,
  fanout: 3,
  htl: 3,
  ae_period: 500,
  running_time: 10_000
}

{results, crashed} =
  Blockchain.Master.start(
    number_of_nodes,
    opts,
    params
  )

IO.inspect(results, label: "Final results")
IO.inspect(crashed, label: "Crashed nodes")
