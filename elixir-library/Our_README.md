# LINFO2345 : Elixir Project

> Proof-of-Work blockchain implemented in Elixir for the Languages and Algorithms for Distributed Applications course

## Group members

- Thomas Blaimont (31062100)
- Théo Cheffert (25882000)

## Implementation and extensions

The `main` branch contains the mandatory implementation: signed transactions, account-based world state, mempool, rumor mongering and anti-entropy, non-blocking mining, block validation, longest-chain selection and fork reconciliation. Network latency, message loss and crashes are handled using the provided course library.

The extensions are implemented on separate Git branches to keep the mandatory version available as a reference.

| Extension | Implementation | Branch |
| --- | --- | --- |
| Gossip tuning and evaluation (★) | Configurable fanout, HTL and anti-entropy period. Experiments measuring transaction coverage, spread latency and duplicate receptions. | [feature/gossip-tuning](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/gossip-tuning) |
| FIFO transactions (★) | Future nonces wait in the mempool. Transactions can only be applied when their nonce is exactly the next one for their sender. | [feature/FIFO](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/FIFO) |
| Byzantine node emulation (★★★, including enhanced variant) | Forged transactions, conflicting spends, invalid PoW blocks and a private-chain attack to study chain rewriting. | [feature/byzantine](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject/tree/feature/byzantine) |

Repository: [LINFO2345-ElixirProject](https://github.com/uclthomasblaimont/LINFO2345-ElixirProject).

The extensions are evaluated separately, not as one combined protocol. See `HOW_TO.md` for branch-specific commands and tests, and `report.pdf` for the evaluation.

## Project structure

```text
LINFO2345-ElixirProject/
├── README.md                         # Project description
├── HOW_TO.md                         # Running and testing guide
├── report.pdf                        # Project report
├── ElixirNousApprendLaVie.png        # Repository illustration
└── elixir-library/                   # Mix project
    ├── mix.exs, mix.lock             # Project and dependencies
    ├── lib/
    │   ├── blockchain/                # Blockchain implementation
    │   └── elixir_library/            # Provided course library
    ├── test/
    │   ├── blockchain/                # Blockchain unit and integration tests
    │   └── elixir_library/            # Course library tests
    ├── examples/
    │   ├── blockchain/                # Simulation and experiment entry points
    │   └── ring/                      # Provided library example
    ├── run_exp.sh, run_all.sh         # Experiment scripts
    ├── results/                      # CSV measurements, plotting script and figures
    └── logs/                         # Raw logs produced by experiments
```

The library's original `README.md`, `DESIGN.md` and `CLAUDE_*.md` are retained in `elixir-library/`. 

The main implementation files under `elixir-library/lib/blockchain/` are:

| File | Role |
| --- | --- |
| `master.ex`, `driver.ex` | Experiment setup, peer initialization, shutdown and final results |
| `client.ex` | Signed transaction workload and local nonce counter |
| `core.ex` | Protocol event loop, gossip, mining and mempool coordination |
| `transaction.ex`, `world_state.ex` | Transaction format, signatures and account state transitions |
| `mempool.ex` | Pending transactions, block selection and revalidation |
| `block.ex`, `blockchain.ex` | Block format, PoW, block tree and fork selection (`Blockchain.Chain`) |
| `mining.ex` | Independent, interruptible mining process |
| `gossip.ex` | Rumor mongering and push-pull anti-entropy |
| `logging.ex` | Timestamped protocol events and hash formatting |

## Generative AI

We used Claude and ChatGPT during the project. We designed the entire architecture ourselves and directly referred to the course materials for the pseudocode and theoretical concepts. However, we asked AI to explain some concepts and translate the pseudocode from certain lecture slides into Elixir. We also consulted websites to better understand Elixir syntax and language-specific features. We used AI to help write some complex tests, diagnose errors, fix bugs, and review our implementations to identify potential mistakes. For the report, we also used AI to generate figures based on our CSV data (python plots) and create TikZ diagrams.


## Limitations

Large simulations may overload the local execution environment and cause final-state collection timeouts (example: for 20,50 nodes). Runs with missing final states from surviving nodes shouldn't be treated as complete measurements. The gossip evaluation measures transaction deliveries rather than total network traffic. The enhanced Byzantine experiment records private-fork publication as success but this doesn't alone establish adoption by every honest node.
