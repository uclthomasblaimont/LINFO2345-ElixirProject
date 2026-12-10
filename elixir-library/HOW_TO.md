# HOW_TO – Running and testing the blockchain

## 1. Setup

Requirements: Elixir 1.15 or later within the 1.x series (`~> 1.15` in `mix.exs`), compatible Erlang/OTP, Mix and Bash. Elixir 1.20.4 / OTP 28 was used during development. Python 3, pandas and matplotlib are only needed to regenerate plots.

From the repository root, on the `main` branch:

```bash
cd elixir-library
mix local.hex --force
mix deps.get
mix compile
```

Unless stated otherwise, run the following commands from `elixir-library/`.

## 2. Run the mandatory implementation

```bash
mix run examples/blockchain/run.exs
```

This runs five nodes for ten seconds. Each account starts with 100 tokens. The script prints protocol events and each responding node's final height, tip and balances, followed by the full results map and crash count.

Change `number_of_nodes`, `opts` or `params` in `examples/blockchain/run.exs` to configure the run. For example, an experiment with one simulated crash and 30% message loss can be launched directly:

```bash
mix run -e 'Blockchain.Master.start(5, [seed: 1, space_size: 100, loss_rate: 30, crash_count: 1, crash_start: 2000, crash_end: 6000], %{running_time: 10_000})'
```

For an end-to-end check of the normal run, verify that all five nodes report, the blockchain grows, no balance is negative and each final world state contains 500 tokens in total. Nodes sharing the same full tip hash must have identical world states. Different tips at shutdown are possible because there is no final convergence phase.

## 3. Test the mandatory features

Run all standard tests:

```bash
mix test
```

The timing-dependent library tests are excluded by default. To include them, run `mix test --include timing`.

The following table gives targeted tests and the properties to check. All paths are relative to `elixir-library/`.

| Feature / source under `lib/blockchain/` | Command | Expected behaviour |
| --- | --- | --- |
| Network bootstrap and faults (`master.ex`, `driver.ex`, course library) | `mix test test/elixir_library/` | Peer startup, message delivery, loss and crash emulation work as specified. |
| Client (`client.ex`) | `mix test test/blockchain/client_test.exs` | Signed submissions, increasing nonces and clean process termination. |
| Transactions (`transaction.ex`) | `mix test test/blockchain/transaction_test.exs` | Valid signatures are accepted, malformed or forged transactions are rejected. |
| World state (`world_state.ex`) | `mix test test/blockchain/world_state_test.exs` | Correct balance and nonce updates, replay and overspending rejection, token conservation for self-transfers. |
| Mempool (`mempool.ex`) | `mix test test/blockchain/mempool_test.exs` | Duplicate and invalid transaction rejection, block capacity, sequential selection and fork reconciliation. |
| Blocks and PoW (`block.ex`) | `mix test test/blockchain/block_test.exs` | Genesis, block hashing, format, difficulty target and PoW checks. |
| Chain (`blockchain.ex`) | `mix test test/blockchain/blockchain_test.exs` | Parent, height and PoW validation, invalid transaction rejection, same-height forks retain the first tip and longer branches replace it. |
| Gossip (`gossip.ex`) | `mix test test/blockchain/gossip_test.exs` | Fanout, HTL decrement, duplicate suppression and recovery of missing items through push-pull anti-entropy. |
| Mining (`mining.ex`) | `mix test test/blockchain/mining_test.exs` | Valid mined blocks, nonce iteration, cancellation and miner termination when the Core stops. |
| Core (`core.ex`) | `mix test test/blockchain/core_test.exs` | Local/remote transaction processing, rejection before forwarding, confirmed transaction removal, missing-parent handling and deferred transaction recovery after a fork. |

In particular, the Core test `restore transactions that become valid after a fork` checks that an accepted transaction temporarily invalidated by a main-chain update is recovered when a competing branch makes it valid again. Together with the mempool and chain tests, it checks our no-transaction-loss mechanism for retained transactions. However, these tests are not a proof of delivery under arbitrary loss or crashes.

## 4. Mandatory experiments and plots

```bash
bash run_exp.sh exp1
bash run_exp.sh exp2
bash run_exp.sh exp3
bash run_exp.sh exp4
# Or run all four:
bash run_all.sh
```

| Experiment | Parameters and measurements |
| --- | --- |
| EXP1 | Number of nodes, maximum block size and difficulty: throughput and inclusion latency. |
| EXP2 | Difficulty and network space (`space_size`): fork rate. |
| EXP3 | Fanout and loss rate: transaction coverage, spread latency and duplicates. |
| EXP4 | Crashes and message loss: protocol performance and fault tolerance. |

The parameter grid and three seeds are defined in `examples/blockchain/experiments.exs`. CSV files are written to `results/expN.csv`, raw logs are written to `logs/expN/`. Each rerun replaces the corresponding CSV, so save existing results first. The current script includes larger node counts, if final-state collection times out, reduce the grid and document the change. Check `reported == nodes - crashed` for each retained run. Do not mix incomplete runs or duplicate reference configurations into the reported averages. Missing inclusion latency when no transaction is included is not zero latency.

To regenerate the mandatory plots:

```bash
python3 -m pip install pandas matplotlib
(cd results && python3 plots_mandatory.py)
```

Figures are written to `results/figures/`. The script reads the CSVs in that directory's parent (`results/`). The supplied historical CSVs may use a different parameter grid from the current script.

## 5. Extensions

The extensions are on separate branches (see the README). The following checkout commands are run from the **repository root**, with a clean working tree. The submitted Git archive contains the branch references. If using a fresh clone, fetch the remote branches first (`git fetch origin`). Preserve generated results outside the repository before switching branches.

### Gossip tuning and evaluation (★)

> [Gossip Branch](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/gossip-tuning)

```bash
git switch --detach origin/feature/gossip-tuning
cd elixir-library
mix deps.get
mix test test/blockchain/gossip_test.exs
bash run_exp.sh exp3
bash run_exp.sh exp5
```

The protocol is unchanged, `examples/blockchain/experiments.exs` passes `fanout`, `htl` and `ae_period` to `Blockchain.Master.start/3`. EXP3 varies fanout and loss. EXP5 varies HTL (1, 3, 5), anti-entropy period (100, 500, 1000 ms) and loss (0%, 30%). Check the CSV columns `survivor_reached_pct`, `spread_ms` and `duplicates_per_tx` to evaluate coverage, latency and redundancy. Coverage should be between 0 and 100%, the metrics describe observed transaction deliveries, not guaranteed delivery or total traffic.

### FIFO transactions (★)

> [FIFO Branch](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/gossip-tuning)

```bash
git switch --detach origin/feature/FIFO
cd elixir-library
mix deps.get
mix test
mix test test/blockchain/world_state_test.exs test/blockchain/mempool_test.exs test/blockchain/blockchain_test.exs test/blockchain/core_test.exs
mix run examples/blockchain/run.exs
bash run_all.sh
```

The main changes are in `lib/blockchain/world_state.ex` (`validate_pending/2` and `validate_tx/2`) and `mempool.ex` (admission and revalidation). The targeted tests check that future nonces remain pending, cannot be selected before their predecessors, survive revalidation, and that blocks with nonce gaps are rejected. The Core test covers out-of-order gossip reception and the adapted fork test covers competing transactions with the same nonce.

Compare the FIFO CSVs with the non-FIFO CSVs from the Gossip tuning branch, using identical configurations, seeds and hardware. EXP3 is particularly useful for comparing throughput, inclusion rate and inclusion latency under loss.

### Regenerate the Gossip and FIFO figures

The scripts expect a ZIP or directory containing `resultsGossipTuning/` and `resultsFIFO/` with their respective `expN.csv` files. The following commands assemble this input from the committed results. Run them from the repository root (or substitute your own saved CSVs):

```bash
DATA=$(mktemp -d)
mkdir -p "$DATA/resultsGossipTuning" "$DATA/resultsFIFO"
for i in 1 2 3 4 5; do
  git show "origin/feature/gossip-tuning:elixir-library/results/exp$i.csv" > "$DATA/resultsGossipTuning/exp$i.csv"
  git show "origin/feature/FIFO:elixir-library/results/exp$i.csv" > "$DATA/resultsFIFO/exp$i.csv"
done

git switch --detach origin/feature/gossip-tuning
python3 elixir-library/results/plot_gossip_tuning.py "$DATA" --out "$DATA/gossip_figures"
git switch --detach origin/feature/FIFO
python3 elixir-library/results/plot_fifo.py "$DATA" --out "$DATA/fifo_figures"
```

The figures are vector PDFs. The scripts use the matching campaign grids and validate their row counts, if using new experimental grids, adapt the expected counts accordingly.

### Byzantine node emulation (★★★)

> [Byzantine Branch](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/byzantine)

```bash
git switch --detach origin/feature/byzantine
cd elixir-library
mix deps.get
mix test test/blockchain/byzantine_test.exs test/blockchain/byzantinefork_test.exs
mix run examples/blockchain/experiments.exs exp5
mix run examples/blockchain/experiments.exs exp6
python3 results/plot.py
```

`lib/blockchain/byzantine.ex` implements the attacks, with integration in the Core and experiment setup. The basic tests check forged signature rejection, invalid PoW rejection and conflicting spends. The enhanced tests check private-fork publication conditions and the replacement of a public branch by a strictly longer private branch, undoing the original payment.

EXP5 measures basic attack attempts and honest-node rejections. EXP6 varies attacker mining speed and confirmation depth to evaluate private-fork attacks. Inspect `results/exp5.csv`, `results/exp6.csv` and the corresponding logs. Both conflicting payments must not appear in the same valid reference chain (`ds_both` should be zero). A `success` outcome in EXP6 records private-fork publication, not independently verified adoption by all honest nodes.

Use the direct Mix commands above: the Byzantine branch's Bash wrappers still refer to the mandatory experiment names. The plotting script writes PNG figures to `figures/` relative to `elixir-library/`.

To return to the mandatory version, go back to the repository root and run `git switch main`.
