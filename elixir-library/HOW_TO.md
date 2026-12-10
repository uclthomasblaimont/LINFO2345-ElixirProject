# How to run and test the blockchain

Run commands from the indicated directory. Each version is a standalone Mix project. There is no need to switch Git branches or merge extensions.

## 1. Requirements and setup

- Elixir (the Mix project requires `~> 1.15`); our experimental environment included Elixir 1.20.4 and Erlang/OTP 28.
- Erlang/OTP with `:crypto` support for secp256k1.
- Bash for the experiment scripts.
- Python 3, pandas and matplotlib only if regenerating report figures.

From the extracted archive root:

```bash
cd mandatory
elixir --version
mix local.hex --force  # only needed if Hex is not installed
mix deps.get
mix compile
mix test
```

Repeat `mix deps.get`, `mix compile` and `mix test` in each extension's directory before running it. The tests tagged `:timing` are excluded by default; `mix test --include timing` also runs them. Tests relying on real scheduling may vary with machine load.

## 2. Run the mandatory blockchain

From `mandatory/`:

```bash
mix run examples/blockchain/run.exs
```

The example launches five nodes for ten seconds and prints event logs, each node's final height, tip and balances, followed by the detailed result map. Expect accepted transactions, mined blocks and final reports. With initial balances of 100 tokens, every reported world state should contain 500 tokens in total. Nodes sharing the same full tip hash must have identical account states. Different tips at shutdown are possible because there is no final convergence phase.

For a direct end-to-end check, run this command from any non-Byzantine version (also works on the Byzantine version with attacks disabled):

```bash
mix run -e '
{results, crashed} = Blockchain.Master.start(5, [seed: 1, space_size: 100], %{difficulty: 6, running_time: 10_000})
finals = results |> Map.values() |> Enum.filter(&is_map/1)
true = crashed == 0 and length(finals) == 5
true = Enum.all?(finals, fn r ->
  accounts = Map.values(r.balances)
  Enum.all?(accounts, &(&1.balance >= 0)) and
    Enum.sum(Enum.map(accounts, & &1.balance)) == 500 and
    r.height == length(r.main_block_hashes) and
    r.confirmed_txs == length(r.confirmed_tx_hashes)
end)
true = Enum.all?(Enum.group_by(finals, & &1.tip), fn {_, rs} ->
  rs |> Enum.map(& &1.balances) |> Enum.uniq() |> length() == 1
end)
true = Enum.any?(finals, &(&1.height > 0 and &1.confirmed_txs > 0))
IO.puts("End-to-end checks passed")
'
```

This checks reporting, token conservation, non-negative balances, chain counts and state consistency for equal tips. It does not prove convergence or absence of all transaction loss. A timeout or a run with no confirmed transactions fails this check rather than silently accepting it.

### Configuration

Edit `examples/blockchain/run.exs` or call `Blockchain.Master.start/3` directly. Its three arguments are the number of nodes, emulator options, and blockchain parameters. Common parameters: `difficulty`, `max_size`, `init_balance`, `hash_delay`, `tx_interval`, `fanout`, `htl`, `ae_period`, `running_time` (times in ms). Common emulator options: `seed`, `space_size`, `loss_rate` (percent), `crash_count`, `crash_start`, `crash_end`.

Example with loss and one configured crash:

```bash
mix run -e 'IO.inspect(Blockchain.Master.start(5, [seed: 1, space_size: 100, loss_rate: 30, crash_count: 1, crash_start: 2000, crash_end: 6000], %{running_time: 10_000}))'
```

Inspect the crash/drop logs and surviving final states. A configured crash is a fault-injection request, not a guarantee of an exact event time.

## 3. Mandatory feature tests

From `mandatory/`, run the complete suite with `mix test`, or use the following targeted commands. All are existing test files. Each test should pass; failures must be investigated before grading.

| Feature | Command | Expected property / implementation |
| --- | --- | --- |
| Bootstrap, network delay, losses and crashes | `mix test test/elixir_library/` | Course controller, emulator and peer/fault tests |
| Client workload | `mix test test/blockchain/client_test.exs` | Signed transactions, increasing nonces, recipients and lifecycle; `Client` |
| Transaction integrity | `mix test test/blockchain/transaction_test.exs` | Format, signature and hash checks; `Transaction` |
| World state | `mix test test/blockchain/world_state_test.exs` | Balance/nonce validation, replay and state transitions; `WorldState` |
| Mempool | `mix test test/blockchain/mempool_test.exs` | Deduplication, capacity, temporary-state selection and reconciliation; `Mempool` |
| Block format and PoW | `mix test test/blockchain/block_test.exs` | Genesis, header/hash, target and format checks; `Block` |
| Block tree and fork handling | `mix test test/blockchain/blockchain_test.exs` | Unknown parent, invalid block rejection, equal-height tie, longer-branch adoption; `Chain` |
| Gossip | `mix test test/blockchain/gossip_test.exs` | Fanout, HTL, duplicate suppression, push-pull and recovery; `Gossip` |
| Mining | `mix test test/blockchain/mining_test.exs` | Valid PoW, nonce search, cancellation and monitoring; `Mining` |
| Core integration | `mix test test/blockchain/core_test.exs` | Transaction/block reception, rejection, missing-parent retry and deferred transaction recovery; `Core` |

For targeted fork reconciliation, use:

```bash
mix test test/blockchain/mempool_test.exs:153
mix test test/blockchain/core_test.exs:178
```

The latter checks that transactions rendered invalid by the current branch can be restored after a fork switch. These tests demonstrate the specific reconciliation scenarios; they do not prove that every transaction ever submitted under arbitrary message loss is recovered. A transaction initially rejected or never delivered can be absent, and the deferred map is not pruned.

## 4. Mandatory experiments and figures

From `mandatory/`:

```bash
bash run_exp.sh exp1
bash run_exp.sh exp2
bash run_exp.sh exp3
bash run_exp.sh exp4
# or run all four:
bash run_all.sh
```

| Experiment | Parameters and metrics |
| --- | --- |
| EXP1 | Number of nodes, block size, difficulty; throughput and inclusion latency |
| EXP2 | Difficulty and `space_size`; fork rate |
| EXP3 | Fanout and loss; transaction coverage and spread latency |
| EXP4 | Crashes and loss; protocol behaviour |

Each run writes a CSV under `results/` and raw logs under `logs/<experiment>/`. The experiment script removes the previous CSV of the selected experiment before writing a new one. Back up `results/` and `logs/` first if preserving measured data. The main script includes large networks up to 50 nodes; on limited hardware these may time out. The supplied mandatory EXP1 CSV is from an earlier, smaller parameter sweep and includes incomplete 50-node runs and repeated baseline rows; it does not represent every configuration in the current main script. Do not treat those rows as valid complete runs.

For a smaller, guarded mandatory campaign use the non-FIFO Gossip tuning version below (EXP1–EXP4). Its protocol modules are identical to the mandatory version. Its archive contains complete results.

Plotting the recorded mandatory data (after reviewing/filtering the problematic EXP1 rows as appropriate):

```bash
python3 -m pip install pandas matplotlib
cd results
python3 plots_mandatory.py
cd ..
```

The plotting script reads the CSVs in its current directory and writes `figures/`. Missing latency means no transaction was included in the observed cohort, not zero latency.

## 5. Gossip tuning extension

From `extensions/gossip-tuning/` (starting at the archive root):

```bash
mix deps.get
mix test
mix test test/blockchain/gossip_test.exs
bash run_exp.sh exp3
bash run_exp.sh exp5
```

EXP3 varies fanout (1–4) and loss (0–50%). EXP5 varies HTL (1, 3, 5), anti-entropy period (100, 500, 1000 ms) and loss (0%, 30%). Every configuration uses three seeds. Inspect `survivor_reached_pct`, `spread_ms` and `duplicates_per_tx` in the CSVs. The scripts reject incomplete final-state collections. The full campaign `bash run_all.sh` produces 207 runs (EXP1–EXP5: 30, 48, 48, 27, 54).

Implementation: `lib/blockchain/gossip.ex`, `master.ex`, `driver.ex`, `core.ex`; experiment settings and metric extraction in `examples/blockchain/experiments.exs`. These metrics cover well-formed transaction receptions, including redundant deliveries, rather than total network traffic. Spread is conditional on observed receptions.

To regenerate the submitted vector figures using the preserved comparison data, from this Mix project:

```bash
python3 results/plot_gossip_tuning.py ../../data/resultsExperiments.zip --out results/figures
```

## 6. FIFO extension

From `extensions/FIFO/` (starting at the archive root):

```bash
mix deps.get
mix test
mix test test/blockchain/world_state_test.exs test/blockchain/mempool_test.exs test/blockchain/blockchain_test.exs test/blockchain/core_test.exs
mix run examples/blockchain/run.exs
```

The tests check that future nonces may enter the mempool, cannot be applied before their predecessors, survive revalidation, and become selectable in order after missing predecessors arrive. A block with a nonce gap must be rejected; conflicting same-nonce transactions cannot both be applied on one branch. Fork reconciliation is also tested.

Implementation: `WorldState.validate_pending/2` is used for admission/revalidation; `WorldState.validate_tx/2` enforces `nonce == last_nonce + 1` for application. `Mempool.select/3` uses the strict state transition and sorted selection. See `lib/blockchain/world_state.ex`, `mempool.ex` and the four test files above.

```bash
bash run_all.sh
python3 results/plot_fifo.py ../../data/resultsExperiments.zip --out results/figures
```

The campaign uses the same configurations as the Gossip tuning version. For a fresh comparison, run both versions on the same machine and preserve the CSVs in separate directories. To plot fresh results, copy the five non-FIFO CSVs into `resultsGossipTuning/` and the five FIFO CSVs into `resultsFIFO/` within a common directory, and pass that directory as the first argument to `plot_fifo.py` instead of the archived ZIP. Use the same input for the Gossip plotting script. The archived results are independent of newly generated CSVs.

## 7. Byzantine extension (basic and enhanced)

From `extensions/byzantine/` (starting at the archive root):

```bash
mix deps.get
mix test
mix test test/blockchain/byzantine_test.exs test/blockchain/byzantinefork_test.exs
```

The basic tests check forged signatures, invalid PoW and double spending. The enhanced tests check conflicting payments, the publication and give-up conditions, and adoption of a strictly longer private branch. Implemented in `lib/blockchain/byzantine.ex`, with attacker scheduling and private mining in `core.ex` and configuration in `master.ex` and `driver.ex`.

To run a single basic attack scenario and an enhanced scenario:

```bash
mix run -e 'Blockchain.Master.start(5, [seed: 1], %{difficulty: 7, byzantine: [3], attack_mode: :basic, time_attack: 500, running_time: 10_000})'
mix run -e 'Blockchain.Master.start(5, [seed: 1], %{difficulty: 7, byzantine: [3], attack_mode: :fork, hash_delay: 10, attacker_delay: 1, attack_depth: 2, max_lag: 4, running_time: 10_000})'
```

Inspect `byzantine: sent ...`, `rejected tx`, `rejected block`, and `attack: ...` messages. Forged transactions and invalid PoW blocks must not be adopted. Competing valid transactions can be received by different nodes, but both must not appear on the same valid chain. In the enhanced scenario a private fork may be published, abandoned or time out; a successful attack is probabilistic. Publication alone is not proof that every honest node adopted the fork or that the conflicting payment was reversed in the final reference chain.

Full experiments:

```bash
bash run_exp.sh exp5   # basic attacks: 42 runs
bash run_exp.sh exp6   # private-fork attack: 120 runs
# or:
bash run_all.sh
cd results
python3 plot.py
cd ..
```

The plot script reads `exp5.csv` and `exp6.csv` from its current directory (`results/`) and writes to `results/figures/`. The Byzantine EXP5 is distinct from the Gossip tuning EXP5. The corrected wrappers in this deliverable invoke the actual `examples/blockchain/experiments.exs` entry point for both attack modes.

## 8. Check the archived CSVs

From the archive root (Python standard library only):

```bash
python3 tools/check_results.py
```

The script reports row counts, repeated configurations and missing final states. It flags the known mandatory EXP1 problems and checks matched FIFO/non-FIFO parameter sets. It is not a replacement for ExUnit or an independent audit of raw logs.
