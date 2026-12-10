# LINFO2345 : Proof-of-Work blockchain in Elixir

## Group members

- Thomas Blaimont (31062100)
- Théo Cheffert (25882000)

## Implemented features

The mandatory implementation uses the course network emulator and includes signed account-based transactions, a world state, a mempool, rumor mongering and push-pull anti-entropy, a block tree, Proof-of-Work mining in a separate process, longest-chain selection and mempool reconciliation after a fork. Deferred transactions are retained for revalidation after a main-chain update.

The following extensions are submitted for review as separate versions of the project:

| Extension | Difficulty | Location |
| --- | --- | --- |
| Gossip tuning and evaluation | ★ | `extensions/gossip-tuning/` |
| FIFO transactions | ★ | `extensions/FIFO/` |
| Byzantine node emulation (basic and enhanced private-fork attack) | ★★★ | `extensions/byzantine/` |

The versions are independent Mix projects, not a single combined implementation. The FIFO and Gossip tuning versions use identical experimental configurations; FIFO modifies transaction admission/application rules. The Byzantine version is based on the non-FIFO protocol. No other elective extensions are submitted for grading.

## Generative AI disclosure

OpenAI ChatGPT was used as an assistant during development: to discuss architecture and algorithms, propose and review Elixir code and tests, diagnose errors, refine experimental metrics, prepare Python plotting scripts, and help draft, revise and format the report (including LaTeX/TikZ figures) and this documentation. The group implemented, adapted and ran the code and experiments locally. AI-generated suggestions were checked through code review, tests and experimental runs; they were not treated as proof of correctness. The `CLAUDE_*.md` files are part of the supplied course-library material and are not, by themselves, a record of the group's AI tool usage.

## Deliverable structure

```text
README.md                     Group, extensions, AI disclosure and structure
HOW_TO.md                     Setup, execution and feature verification guide
report.pdf                    Final report (to be placed at the archive root)
mandatory/                    Main implementation and mandatory experiments
extensions/
  gossip-tuning/              Non-FIFO version with EXP5 and tuning plots
  FIFO/                       FIFO version with matching EXP1–EXP5 and plots
  byzantine/                  Basic and enhanced attack implementation
data/                        Archived FIFO and non-FIFO CSVs for comparison
tools/check_results.py       CSV completeness/consistency checks
```

Each version contains the following files and directories (some files are extension-specific):

| Path | Purpose |
| --- | --- |
| `mix.exs`, `mix.lock`, `.formatter.exs` | Mix project, dependencies and formatter configuration |
| `lib/blockchain/master.ex`, `driver.ex` | Experiment setup, peer configuration and final-state collection |
| `lib/blockchain/client.ex` | Signed transaction workload and client lifecycle |
| `lib/blockchain/core.ex` | Protocol event loop, transaction/block handling, mining coordination, mempool reconciliation |
| `lib/blockchain/transaction.ex`, `world_state.ex` | Transaction representation, signatures, account state and state transitions |
| `lib/blockchain/mempool.ex` | Pending transactions, selection and revalidation |
| `lib/blockchain/block.ex`, `blockchain.ex` | Block format, hashing, PoW checks and block tree (`Blockchain.Chain`) |
| `lib/blockchain/mining.ex` | Interruptible mining process |
| `lib/blockchain/gossip.ex`, `logging.ex` | Rumor mongering, anti-entropy and event logging |
| `lib/blockchain/byzantine.ex` | Attack generation and private-fork rules (Byzantine version only) |
| `lib/elixir_library/`, `lib/elixir_library.ex` | Provided course network emulator, experiment controller, peer/fault handling and cryptography |
| `examples/blockchain/run.exs` | Single configurable blockchain run |
| `examples/blockchain/experiments.exs` | Parameter sweeps and CSV/log generation |
| `run_exp.sh`, `run_all.sh` | Experiment launch scripts |
| `test/blockchain/` | Blockchain unit and component/integration tests |
| `test/elixir_library/`, `test/elixir_library_test.exs` | Supplied course-library tests |
| `test/test_helper.exs` | ExUnit configuration; timing tests excluded by default |
| `results/` | Recorded CSV measurements, plotting code and generated figures |
| `examples/ring/`, `README.md`, `DESIGN.md`, `CLAUDE_*.md` | Supplied course-library examples and documentation |
| `SOURCE_COMMIT.txt` | Original Git reference and full commit hash |

`data/resultsExperiments.zip` contains the original two matched experimental datasets (207 simulations per version). The copies in the corresponding extension directories are also included. Generated build files, dependency caches, stale logs and old backup CSVs are not needed to run the project and are omitted. New logs are generated under `logs/` by the experiment scripts.

## Experimental limitations

The experiments use a single BEAM VM per run and wall-clock scheduling; a fixed seed does not guarantee identical execution. With many peers, final-state collection may time out even without a simulated crash. The archived mandatory EXP1 data contain three incomplete 50-node runs and a repeated baseline configuration. They should not be treated as complete observations or independent replicates. The matched Gossip/FIFO datasets use smaller networks (3–10 nodes in the scalability sweep) and have complete final-state reporting. Gossip measures transaction dissemination rather than total bandwidth or block dissemination. FIFO performance measurements do not directly measure the time spent waiting for missing nonces.

The source snapshots preserve the protocol code of the listed commits. The Byzantine Bash wrappers have been adjusted to run the two actual Byzantine experiments (EXP5 and EXP6). See [HOW_TO.md](HOW_TO.md) for all commands.
