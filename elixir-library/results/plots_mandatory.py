"""Plots of the 4 mandatory experiments for the report.

    figures/exp1_inclusion_throughput.png  (N, block size B, difficulty d)
    figures/exp2_fork_rate.png             (difficulty x network latency)
    figures/exp3_gossip.png                (fanout k x loss rate)
    figures/exp4_crashes_loss.png          (crashed nodes x loss rate)

Every point is the mean over the seeds; error bars are the standard deviation.

Usage (from elixir-library/):
    python3 scripts/plots_main.py       # reads results/exp1.csv ... exp4.csv
Dependencies: pip install pandas matplotlib
"""
from pathlib import Path

import matplotlib.pyplot as plt
import pandas as pd

RES, OUT = Path("./"), Path("figures")
OUT.mkdir(exist_ok=True)

# Default values of the base configuration (see scripts/experiments.exs)
BASE = {"nodes": 5, "max_size": 10, "difficulty": 8}

# Fixed categorical palette (blue, orange, aqua, yellow), text in neutral grey
C = ["#257de0", "#f47230", "#00b894", "#f2a600"]
TXT2 = "#666666"

plt.rcParams.update({
    "figure.dpi": 150, "savefig.dpi": 200, "font.size": 10,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.edgecolor": TXT2, "xtick.color": TXT2, "ytick.color": TXT2,
    "axes.grid": True, "grid.color": "#e5e5e5", "axes.axisbelow": True,
    "legend.frameon": False,
})


def load(name):
    df = pd.read_csv(RES / f"{name}.csv")
    df["inclusion_s"] = df.inclusion_ms / 1000
    df["spread_s"] = df.spread_ms / 1000
    return df


def line(ax, df, x, y, color, label=None):
    """Mean of y for each value of x, with the std over seeds as error bars."""
    g = df.groupby(x)[y].agg(["mean", "std"]).reset_index()
    ax.errorbar(g[x], g["mean"], yerr=g["std"].fillna(0), fmt="-o", color=color,
                lw=2, ms=6, capsize=3, label=label)


def save(fig, name, seeds):
    fig.text(0.99, 0.005, f"mean ± std over {seeds} seeds", ha="right",
             fontsize=8, color=TXT2)
    fig.tight_layout(rect=(0, 0.02, 1, 1))
    fig.savefig(OUT / name, bbox_inches="tight")
    plt.close(fig)
    print("wrote", OUT / name)


# ============ exp1: inclusion time and throughput vs N, B, d ============
e1 = load("exp1")
params = [("nodes", "Number of nodes N"), ("max_size", "Block size B (txs)"),
          ("difficulty", "Difficulty d (bits)")]
fig, axes = plt.subplots(2, 3, figsize=(10, 5.6), sharey="row")
for j, (p, label) in enumerate(params):
    # vary one parameter, keep the two others at their base value
    others = [q for q, _ in params if q != p]
    sub = e1[(e1[others[0]] == BASE[others[0]]) & (e1[others[1]] == BASE[others[1]])]
    line(axes[0, j], sub, p, "throughput", C[0])
    line(axes[1, j], sub, p, "inclusion_s", C[1])
    axes[1, j].set_xlabel(label)
    axes[0, j].set_xticks(sorted(sub[p].unique()))
    axes[1, j].set_xticks(sorted(sub[p].unique()))
axes[0, 0].set_ylabel("Throughput (tx/s)")
axes[1, 0].set_ylabel("Inclusion time (s)")
fig.suptitle("Exp. 1: throughput and inclusion time", x=0.01, ha="left")
save(fig, "exp1_inclusion_throughput.png", e1.seed.nunique())

# ============ exp2: fork rate vs network latency, one line per difficulty ============
e2 = load("exp2")
fig, ax = plt.subplots(figsize=(6, 4))
for i, d in enumerate(sorted(e2.difficulty.unique())):
    line(ax, e2[e2.difficulty == d], "space", "fork_rate", C[i], f"d = {d}")
spaces = sorted(e2.space.unique())
ax.set_xscale("log")
ax.set_xticks(spaces, [str(s) for s in spaces])
ax.set_xlabel("Network size :space_size (higher = more latency)")
ax.set_ylabel("Fork rate (% of mined blocks abandoned)")
ax.set_title("Exp. 2: fork rate", loc="left")
ax.legend(title="difficulty")
save(fig, "exp2_fork_rate.png", e2.seed.nunique())

# ============ exp3: gossip coverage and time vs loss, one line per fanout ============
e3 = load("exp3")
fig, axes = plt.subplots(1, 2, figsize=(9, 3.8))
for i, k in enumerate(sorted(e3.fanout.unique())):
    sub = e3[e3.fanout == k]
    line(axes[0], sub, "loss", "reached_pct", C[i], f"k = {k}")
    line(axes[1], sub, "loss", "spread_s", C[i], f"k = {k}")
for ax in axes:
    ax.set_xlabel("Message loss rate (%)")
    ax.set_xticks(sorted(e3.loss.unique()))
axes[0].set_ylabel("Nodes that received the tx (%)")
axes[1].set_ylabel("Time to reach them (s)")
axes[0].legend(title="fanout")
fig.suptitle("Exp. 3: gossip dissemination", x=0.01, ha="left")
save(fig, "exp3_gossip.png", e3.seed.nunique())

# ============ exp4: crashes and message loss ============
e4 = load("exp4")
panels = [("survivor_reached_pct", "Surviving nodes reached (%)"),
          ("fork_rate", "Fork rate (%)"),
          ("throughput", "Throughput (tx/s)")]
fig, axes = plt.subplots(1, 3, figsize=(11, 3.8))
for i, c in enumerate(sorted(e4.crashes.unique())):
    sub = e4[e4.crashes == c]
    for ax, (col, _) in zip(axes, panels):
        line(ax, sub, "loss", col, C[i], f"{c} crashed")
for ax, (_, ylabel) in zip(axes, panels):
    ax.set_xlabel("Message loss rate (%)")
    ax.set_ylabel(ylabel)
    ax.set_xticks(sorted(e4.loss.unique()))
handles, labels = axes[0].get_legend_handles_labels()
fig.legend(handles, labels, ncol=3, loc="lower center", bbox_to_anchor=(0.5, -0.06))
fig.suptitle("Exp. 4: crashed nodes and message loss", x=0.01, ha="left")
save(fig, "exp4_crashes_loss.png", e4.seed.nunique())