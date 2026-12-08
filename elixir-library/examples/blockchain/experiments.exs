defmodule Experiments do
  base = %{
    nodes: 5,
    max_size: 10,
    difficulty: 8,
    fanout: 3,
    loss: 0,
    space: 100,
    crashes: 0,
    running_time: 10_000
  }

  experiments = %{
    "exp1" =>
      for(n <- [5, 10, 20], do: %{nodes: n}) ++
        for(b <- [2, 50], do: %{max_size: b}) ++ for(d <- [6, 10], do: %{difficulty: d}),
    "exp2" => for(d <- [6, 8, 10], s <- [10, 100, 500, 1000], do: %{difficulty: d, space: s}),
    "exp3" =>
      for(fanout <- [1, 2, 3, 4], do: %{fanout: fanout}) ++
        for(loss <- [0, 10, 30, 50], do: %{loss: loss}),
    "exp4" =>
      for(c <- [0, 1, 2], do: %{crashes: c}) ++ for(loss <- [0, 20, 40], do: %{loss: loss})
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
        Map.take(p, [:difficulty, :max_size, :fanout, :running_time])
      )

    Process.group_leader(self(), console)
    {_, log} = StringIO.contents(io)
    log = String.replace(log, ~r/\e\[[0-9;]*m/, "")

    File.write!(
      "logs/#{name}/seed#{seed}_#{Enum.map_join(variant, "_", fn {k, v} -> "#{k}#{v}" end)}.log",
      log
    )

    # final state: node with the longest chain
    ref = results |> Map.values() |> Enum.max_by(& &1.height)
    # the core already excludes genesis
    mined = ref.known_blocks
    chain_txs = ref.confirmed_txs

    # log events: [t ms] node-i: message (txs created in the last 2 s are not measured)
    events =
      for [_, t, n, m] <- Regex.scan(~r/\[(\d+) ms\] node-(\d+): (.*)/, log),
          do: {String.to_integer(t), String.to_integer(n), m}

    created =
      for {t, _, "created tx " <> h} <- events, t < p.running_time - 2_000, into: %{}, do: {h, t}

    received =
      Enum.group_by(
        for({t, n, "received tx " <> r} <- events, do: {hd(String.split(r)), n, t}),
        &elem(&1, 0)
      )

    mined_at =
      for {t, _, "mined block" <> r} <- events,
          [_, hs] <- [Regex.run(~r/txs:(.*)\)/, r)],
          h <- String.split(hs),
          reduce: %{},
          do: (acc -> Map.put_new(acc, h, t))

    avg = fn l -> if l == [], do: 0, else: Float.round(Enum.sum(l) / length(l), 1) end
    inclusion = for {h, t0} <- created, Map.has_key?(mined_at, h), do: mined_at[h] - t0
    spread = for {h, _t0} <- created, do: Enum.uniq_by(Map.get(received, h, []), &elem(&1, 1))
    reached = Enum.map(spread, &(100 * min(length(&1) + 1, p.nodes) / p.nodes))

    spread_ms =
      for {{_, t0}, rs} <- Enum.zip(created, spread),
          do: Enum.max([0 | Enum.map(rs, &(elem(&1, 2) - t0))])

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
      height: ref.height,
      mined: mined,
      fork_rate: Float.round(100 * (mined - ref.height) / max(mined, 1), 1),
      throughput: Float.round(chain_txs / (p.running_time / 1000), 2),
      included_pct: Float.round(100 * length(inclusion) / max(map_size(created), 1), 1),
      inclusion_ms: avg.(inclusion),
      reached_pct: avg.(reached),
      spread_ms: avg.(spread_ms)
    ]

    unless File.exists?(csv), do: File.write!(csv, Enum.map_join(row, ",", &elem(&1, 0)) <> "\n")
    File.write!(csv, Enum.map_join(row, ",", &elem(&1, 1)) <> "\n", [:append])
    IO.puts("#{name} " <> Enum.map_join(row, " ", fn {k, v} -> "#{k}=#{v}" end))
  end
end
