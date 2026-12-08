defmodule Experiments do
  base = %{
    nodes: 5,
    max_size: 10,
    difficulty: 8,
    fanout: 3,
    loss: 0,
    space: 100,
    crashes: 0,
    running_time: 10_000,
    htl: 3,
    ae_period: 500
  }

  # EXP1 : Inclusion et throughput, EXP2 : Fork rate, EXP3 : Gossip, EXP4 : Crashs et pertes
  experiments = %{
    "exp1" =>
      for(n <- [3, 5, 7, 10], do: %{nodes: n}) ++
        for(b <- [2, 25, 50], do: %{max_size: b}) ++
        for(d <- [6, 10, 12], do: %{difficulty: d}),
    "exp2" => for(d <- [6, 8, 10, 12], s <- [10, 100, 500, 1000], do: %{difficulty: d, space: s}),
    "exp3" => for(k <- [1, 2, 3, 4], loss <- [0, 10, 30, 50], do: %{fanout: k, loss: loss}),
    "exp4" => for(c <- [0, 1, 2], loss <- [0, 20, 40], do: %{crashes: c, loss: loss}),
    "exp5" =>
      for htl <- [1, 3, 5],
          ae <- [100, 500, 1000],
          loss <- [0, 30] do
        %{htl: htl, ae_period: ae, loss: loss}
      end
  }

  [name] = System.argv()
  File.mkdir_p!("results")
  File.mkdir_p!("logs/#{name}")
  csv = "results/#{name}.csv"
  File.rm(csv)

  for seed <- [1, 2, 3], variant <- experiments[name] do
    p = Map.merge(base, variant)

    opts = [
      seed: seed,
      loss_rate: p.loss,
      space_size: p.space,
      crash_count: p.crashes,
      crash_start: 2000,
      crash_end: 6000
    ]

    # run, capturing the output of every node (they inherit this group leader)
    {:ok, io} = StringIO.open("")
    console = Process.group_leader()
    Process.group_leader(self(), io)

    {results, crashed} =
      Blockchain.Master.start(
        p.nodes,
        opts,
        Map.take(p, [:difficulty, :max_size, :fanout, :running_time, :htl, :ae_period])
      )

    Process.group_leader(self(), console)
    {_, log} = StringIO.contents(io)
    StringIO.close(io)
    log = String.replace(log, ~r/\e\[[0-9;]*m/, "")

    File.write!(
      "logs/#{name}/seed#{seed}_#{Enum.map_join(variant, "_", fn {k, v} -> "#{k}#{v}" end)}.log",
      log
    )

    # final state: node with the longest chain
    # Keep only nodes that successfully reported their final state
    nodes = results |> Map.values() |> Enum.filter(&is_map/1)

    if nodes == [] do
      raise "No valid final blockchain state"
    end

    if length(nodes) != p.nodes - crashed do
      raise "Incomplete final states: #{length(nodes)}/#{p.nodes - crashed}"
    end

    # Select the longest chain, with a deterministic tie-break
    ref = Enum.max_by(nodes, fn node -> {node.height, node.tip} end)

    main_hashes =
      ref.main_block_hashes
      |> Enum.map(&Blockchain.Logging.full/1)
      |> MapSet.new()

    chain_txs = ref.confirmed_txs

    # ===== Extriare les évenments des logs ===== #
    events =
      for [_, t, n, m] <-
            Regex.scan(~r/\[(\d+) ms\] node-(\d+): (.*)/, log) do
        {String.to_integer(t), String.to_integer(n), m}
      end

    # Logs from concurrent processes may arrive out of chronological order.
    events = Enum.sort_by(events, &elem(&1, 0))

    # Transactions accepted by their origin node.
    # Ignore the last two seconds of transaction creation.
    created =
      for {t, n, "created tx " <> hash} <- events,
          t < p.running_time - 2_000,
          into: %{} do
        {hash, {n, t}}
      end

    # All well-formed transaction deliveries, including duplicates.
    received =
      for {t, n, "delivered tx " <> message} <- events do
        hash = hd(String.split(message))
        {hash, n, t}
      end

    received = Enum.group_by(received, &elem(&1, 0))

    # All locally accepted mined blocks.
    mined_blocks =
      for {t, _, message} <- events,
          [_, hash, txs] <- [
            Regex.run(
              ~r/^mined block \d+ \(hash ([0-9a-f]{64}), \d+ txs: (.*)\)$/,
              message
            )
          ] do
        {hash, t, String.split(txs)}
      end

    # ===== Fork Rate ===== #
    mined_hashes =
      mined_blocks
      |> Enum.map(&elem(&1, 0))
      |> MapSet.new()

    mined = MapSet.size(mined_hashes)

    # Ensure that the final reference chain matches the mining logs.
    unless MapSet.subset?(main_hashes, mined_hashes) do
      raise "Some main-chain blocks are missing from the mining logs"
    end

    abandoned =
      mined_hashes
      |> MapSet.difference(main_hashes)
      |> MapSet.size()

    fork_rate =
      if mined == 0 do
        nil
      else
        Float.round(100 * abandoned / mined, 1)
      end

    # ===== Latence d'inclusion ===== #
    # Keep only transactions included in the final reference chain.
    mined_at =
      for {hash, t, txs} <- mined_blocks,
          MapSet.member?(main_hashes, hash),
          tx_hash <- txs,
          reduce: %{} do
        acc -> Map.put_new(acc, tx_hash, t)
      end

    inclusion =
      for {hash, {_origin, t0}} <- created,
          {:ok, t} <- [Map.fetch(mined_at, hash)] do
        t - t0
      end

    # ===== Gossip Metrics ===== #
    # Nodes that successfully reported a final state.
    survivors =
      nodes
      |> Enum.map(fn node ->
        node.node
        |> String.replace_prefix("node-", "")
        |> String.to_integer()
      end)
      |> MapSet.new()

    gossip_stats =
      for {hash, {origin, t0}} <- created do
        deliveries = Map.get(received, hash, [])

        # Store only the first delivery time for each node.
        first_seen =
          Enum.reduce(deliveries, %{origin => t0}, fn
            {_, node, t}, acc ->
              Map.put_new(acc, node, t)
          end)

        reached_nodes =
          first_seen
          |> Map.keys()
          |> MapSet.new()

        coverage =
          100 * map_size(first_seen) / p.nodes

        survivor_coverage =
          100 *
            MapSet.size(MapSet.intersection(reached_nodes, survivors)) /
            MapSet.size(survivors)

        spread =
          first_seen
          |> Map.values()
          |> Enum.max()
          |> Kernel.-(t0)

        duplicates =
          length(deliveries) - (map_size(first_seen) - 1)

        %{
          coverage: coverage,
          survivor_coverage: survivor_coverage,
          spread: spread,
          duplicates: duplicates
        }
      end

    avg = fn values ->
      if values == [] do
        nil
      else
        Float.round(Enum.sum(values) / length(values), 1)
      end
    end

    row = [
      seed: seed,
      nodes: p.nodes,
      max_size: p.max_size,
      difficulty: p.difficulty,
      fanout: p.fanout,
      loss: p.loss,
      space: p.space,
      crashes: p.crashes,
      crashed: crashed,
      reported: length(nodes),
      height: ref.height,
      mined: mined,
      abandoned: abandoned,
      fork_rate: fork_rate,
      confirmed_txs: chain_txs,
      throughput: Float.round(chain_txs / (p.running_time / 1000), 2),
      created_txs: map_size(created),
      included_txs: length(inclusion),
      included_pct:
        if(map_size(created) == 0,
          do: nil,
          else: Float.round(100 * length(inclusion) / map_size(created), 1)
        ),
      inclusion_ms: avg.(inclusion),
      reached_pct: avg.(Enum.map(gossip_stats, & &1.coverage)),
      survivor_reached_pct: avg.(Enum.map(gossip_stats, & &1.survivor_coverage)),
      spread_ms: avg.(Enum.map(gossip_stats, & &1.spread)),
      duplicate_receptions:
        gossip_stats
        |> Enum.map(& &1.duplicates)
        |> Enum.sum(),
      htl: p.htl,
      ae_period: p.ae_period,
      duplicates_per_tx: avg.(Enum.map(gossip_stats, & &1.duplicates)),
      running_time: p.running_time
    ]

    unless File.exists?(csv), do: File.write!(csv, Enum.map_join(row, ",", &elem(&1, 0)) <> "\n")
    File.write!(csv, Enum.map_join(row, ",", &elem(&1, 1)) <> "\n", [:append])
    IO.puts("#{name} " <> Enum.map_join(row, " ", fn {k, v} -> "#{k}=#{v}" end))
  end
end
