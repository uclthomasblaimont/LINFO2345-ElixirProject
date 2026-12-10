# Mesures de l'extension byzantine. Résultats : results/<exp>.csv, logs : logs/<exp>/
#   mix run scripts/byzantine.exs exp5   -> attaques de base (tx forgée, double dépense, bloc PoW invalide)
#   mix run scripts/byzantine.exs exp6   -> attaque 51 % (fork privé) : quand réussit-elle ?
defmodule ByzExperiments do
  @base %{
    nodes: 5, max_size: 10, difficulty: 7, fanout: 3, running_time: 10_000,
    hash_delay: 10, byzantine: [], attack_mode: :basic, attacker_delay: 10,
    attack_depth: 2, time_attack: 500, max_lag: 4
  }

  # {seeds, variantes}
  # exp5 : nombre de nœuds × nombre d'attaquants × fréquence des attaques ([] = témoin)
  #   N = 5  : 0, 1, 2 attaquants        N = 10 : 0, 1, 2, 4 attaquants
  #   une attaque toutes les 500 ms (2/s) ou toutes les 100 ms (10/s) par attaquant
  def experiment("exp5"),
    do:
      {1..3,
       for({n, bs} <- [{5, [[], [3], [2, 4]]}, {10, [[], [3], [2, 4], [2, 4, 6, 8]]}],
           b <- bs, t <- [500, 100],
           do: %{nodes: n, byzantine: b, time_attack: t})}

  # exp6 : puissance de l'attaquant (délai par essai, plus petit = plus fort) × confirmations k
  def experiment("exp6"),
    do:
      {1..8,
       for(a <- [1, 2, 3, 5, 10], k <- [1, 2, 4],
         do: %{byzantine: [3], attack_mode: :fork, attacker_delay: a, attack_depth: k, time_attack: 2_000}
       )}

  def run(name) do
    {seeds, variants} = experiment(name)
    File.mkdir_p!("results")
    File.mkdir_p!("logs/#{name}")
    csv = "results/#{name}.csv"
    File.rm(csv)

    for seed <- seeds, v <- variants do
      p = Map.merge(@base, v)

      {log, {results, _crashed}} =
        capture(fn -> Blockchain.Master.start(p.nodes, [seed: seed], Map.delete(p, :nodes)) end)

      File.write!("logs/#{name}/seed#{seed}_#{tag(v)}.log", log)
      ev = events(log)
      row = [seed: seed] ++ params(p) ++ common(p, ev, results) ++ specific(name, p, ev, results)

      unless File.exists?(csv), do: File.write!(csv, Enum.map_join(row, ",", &elem(&1, 0)) <> "\n")
      File.write!(csv, Enum.map_join(row, ",", &elem(&1, 1)) <> "\n", [:append])
      IO.puts("#{name} " <> Enum.map_join(row, " ", fn {k, x} -> "#{k}=#{x}" end))
    end
  end

  # ===== Métriques communes : les nœuds honnêtes restent-ils corrects ? =====
  defp common(p, ev, results) do
    byz = p.byzantine
    {finals, ref} = reference(p, results)
    main = MapSet.new(ref.main_block_hashes, &Blockchain.Logging.full/1)

    # blocs minés par les honnêtes ; ceux hors de la chaîne finale = forks abandonnés
    mined =
      for {_, n, "mined block " <> m} <- ev, n not in byz,
          [_, h] <- [Regex.run(~r/hash ([0-9a-f]{64})/, m)], uniq: true, do: h

    abandoned = Enum.count(mined, &(not MapSet.member?(main, &1)))

    [
      height: ref.height,
      same_tip_pct: pct(Enum.count(finals, &(&1.tip == ref.tip)), length(finals)),
      total_tokens: total(ref.balances),
      fork_rate: pct(abandoned, length(mined)),
      throughput: Float.round(ref.confirmed_txs / (p.running_time / 1000), 2)
    ]
  end

  # ===== exp5 : combien d'objets invalides les honnêtes rejettent, et pourquoi =====
  defp specific("exp5", p, ev, results) do
    # attaques envoyées par les nœuds byzantins, par type
    attack_freq =
      for({_, n, m} <- ev, n in p.byzantine, t = attack_type(m), do: t) |> Enum.frequencies()

    # rejets observés chez les nœuds honnêtes, par raison
    f =
      for({_, n, m} <- ev, n not in p.byzantine,
          [_, r] <- [Regex.run(~r/^rejected (?:tx|block) .*\((\w+)/, m)], do: r)
      |> Enum.frequencies()

    honest = p.nodes - length(p.byzantine)
    forged = Map.get(attack_freq, :forged_tx, 0)
    invalid = Map.get(attack_freq, :invalid_block, 0)
    rej_sig = Map.get(f, "invalid_signature", 0)
    rej_pow = Map.get(f, "invalid_pow", 0)

    # double dépenses : combien des deux versions sont dans la chaîne finale ? (0, 1 ou 2)
    {_, ref} = reference(p, results)
    chain = Enum.map(ref.confirmed_tx_hashes, &Blockchain.Logging.full/1)
    in_chain = fn short -> Enum.any?(chain, &String.starts_with?(&1, short)) end

    ds =
      for({_, n, m} <- ev, n in p.byzantine,
          [_, a, b] <- [Regex.run(~r/^byzantine: sent double spend (\w+) \/ (\w+)/, m)],
          do: Enum.count([a, b], in_chain))
      |> Enum.frequencies()

    [
      atk_total: attack_freq |> Map.values() |> Enum.sum(),
      atk_forged: forged,
      atk_double: Map.get(attack_freq, :double_spend, 0),
      atk_invalid_block: invalid,
      rej_signature: rej_sig,
      rej_pow: rej_pow,
      # 100 % = chaque honnête a rejeté chaque attaque de ce type
      rej_sig_pct: pct(rej_sig, forged * honest),
      rej_pow_pct: pct(rej_pow, invalid * honest),
      # sort des doubles dépenses : aucune version / exactement une / les deux dans la chaîne
      ds_none: Map.get(ds, 0, 0),
      ds_one: Map.get(ds, 1, 0),
      ds_both: Map.get(ds, 2, 0)
    ]
  end

  # ===== exp6 : l'attaque réussit-elle, en combien de temps, avec quelle part de minage =====
  defp specific("exp6", p, ev, _results) do
    byz = p.byzantine
    find = fn prefix -> Enum.find(ev, fn {_, n, m} -> n in byz and String.starts_with?(m, prefix) end) end
    fork = find.("attack: fork")
    done = find.("attack: publish") || find.("attack: gave up")

    outcome =
      cond do
        fork == nil -> "no_fork"
        done == nil -> "timeout"
        String.starts_with?(elem(done, 2), "attack: publish") -> "success"
        true -> "gave_up"
      end

    t0 = fork && elem(fork, 0)
    t1 = if done, do: elem(done, 0), else: p.running_time
    during = fn t -> t0 != nil and t >= t0 and t <= t1 end

    private = Enum.count(ev, fn {t, n, m} -> n in byz and m =~ "mined private block" and during.(t) end)

    honest =
      Enum.count(ev, fn {t, n, m} ->
        n not in byz and String.starts_with?(m, "mined block") and during.(t)
      end)

    # nœuds honnêtes qui ont basculé sur la chaîne de l'attaquant après publication
    switched =
      for({t, n, m} <- ev, outcome == "success", n not in byz, t >= t1,
          m =~ "switch to new tip", uniq: true, do: n)
      |> length()

    # part théorique : vitesse attaquant / vitesse totale (vitesse = 1 / délai par essai)
    atk = 1 / p.attacker_delay
    hon = (p.nodes - length(byz)) / p.hash_delay

    [
      outcome: outcome,
      attack_ms: if(outcome in ["success", "gave_up"], do: t1 - t0),
      private_blocks: private,
      honest_blocks: honest,
      theo_share: Float.round(100 * atk / (atk + hon), 1),
      attacker_share: pct(private, private + honest),
      switched_nodes: switched
    ]
  end

  # ===== Outils =====
  # états finaux des nœuds honnêtes, et celui qui a la plus longue chaîne (la référence)
  defp reference(p, results) do
    finals = for {_, r} <- results, is_map(r), node_id(r.node) not in p.byzantine, do: r
    {finals, Enum.max_by(finals, &{&1.height, &1.tip})}
  end

  # capture la sortie de tous les nœuds (ils héritent du group leader)
  defp capture(fun) do
    {:ok, io} = StringIO.open("")
    console = Process.group_leader()
    Process.group_leader(self(), io)
    res = try do: fun.(), after: Process.group_leader(self(), console)
    {_, out} = StringIO.contents(io)
    {String.replace(out, ~r/\e\[[0-9;]*m/, ""), res}
  end

  # "[t ms] node-n: message" -> {t, n, message}, triés par temps
  defp events(log) do
    for([_, t, n, m] <- Regex.scan(~r/\[(\d+) ms\] node-(\d+): (.*)/, log),
        do: {String.to_integer(t), String.to_integer(n), m})
    |> Enum.sort_by(&elem(&1, 0))
  end

  # byzantine écrit comme une liste entre guillemets : "[]", "[3]", "[2, 4]"
  defp params(p),
    do: [nodes: p.nodes, byzantine: "\"#{inspect(p.byzantine)}\"", time_attack: p.time_attack,
         attack_mode: p.attack_mode, hash_delay: p.hash_delay,
         attacker_delay: p.attacker_delay, attack_depth: p.attack_depth]

  defp tag(v), do: Enum.map_join(v, "_", fn {k, x} -> "#{k}#{fmt(x)}" end)
  defp fmt([]), do: "none"
  defp fmt(l) when is_list(l), do: Enum.join(l, "+")
  defp fmt(x), do: x

  defp node_id("node-" <> i), do: String.to_integer(i)
  defp pct(_, 0), do: nil
  defp pct(a, b), do: Float.round(100 * a / b, 1)

  # somme des soldes, quel que soit le format (map adresse => compte, liste, entiers)
  defp total(b) when is_map(b), do: total(Map.to_list(b))
  defp total(b), do: b |> Enum.map(&amount/1) |> Enum.sum()
  defp amount({_, x}), do: amount(x)
  defp amount(%{balance: x}), do: x
  defp amount(x) when is_integer(x), do: x

  # type d'attaque d'après le texte du log de l'attaquant (nil si ce n'est pas une attaque)
  defp attack_type(m) do
    cond do
      m =~ ~r/forged/i -> :forged_tx
      m =~ ~r/double/i -> :double_spend
      m =~ ~r/invalid.?block/i -> :invalid_block
      true -> nil
    end
  end
end

case System.argv() do
  [name] when name in ["exp5", "exp6"] -> ByzExperiments.run(name)
  _ -> IO.puts("usage : mix run scripts/byzantine.exs exp5|exp6")
end
