"""Plots of the Byzantine extension for the report:
    figures/exp5_attacks.png  (basic attacks)
    figures/exp6_success.png  (51 % attack)

Usage (from elixir-library/):
    python3 scripts/plots.py            # reads results/exp5.csv and results/exp6.csv
                                        # writes figures/*.png
Dependencies: pip install pandas matplotlib
"""
from math import exp, factorial
from pathlib import Path

import matplotlib.pyplot as plt
import pandas as pd

RES, OUT = Path("results"), Path("figures")
OUT.mkdir(exist_ok=True)

# Fixed categorical palette (order: blue, orange, aqua), text in neutral grey
C = ["#257de0", "#f47230", "#00b894"]
GRID, TXT2 = "#e5e5e5", "#666666"

plt.rcParams.update({
    "figure.dpi": 150, "savefig.dpi": 200, "font.size": 10,
    "axes.spines.top": False, "axes.spines.right": False,
    "axes.edgecolor": TXT2, "axes.labelcolor": "#191919",
    "xtick.color": TXT2, "ytick.color": TXT2,
    "axes.grid": True, "grid.color": GRID, "grid.linewidth": 0.8,
    "axes.axisbelow": True, "legend.frameon": False,
})


def save(fig, name):
    fig.tight_layout()
    fig.savefig(OUT / name, bbox_inches="tight")
    plt.close(fig)
    print("wrote", OUT / name)


def nakamoto(q, z):
    """Probability that an attacker with share q catches up z blocks (Nakamoto 2008, §11)."""
    p = 1 - q
    if q >= p:
        return 1.0
    lam = z * q / p
    return 1 - sum(exp(-lam) * lam**k / factorial(k) * (1 - (q / p) ** (z - k))
                   for k in range(z + 1))


# ======================= exp6: 51 % attack =======================
d = pd.read_csv("exp6.csv")
d["success"] = d.outcome == "success"
ks = sorted(d.attack_depth.unique())
n_seeds = d.seed.nunique()

# --- Success rate vs. attacker power, one curve per k ---
rate = d.pivot_table(index="theo_share", columns="attack_depth",
                     values="success", aggfunc="mean") * 100
fig, ax = plt.subplots(figsize=(6.4, 4.4))
qs = [x / 100 for x in range(5, 100)]
for i, k in enumerate(ks):
    ax.plot(rate.index, rate[k], "-o", color=C[i], lw=2, ms=6, label=f"measured, k = {k}")
    ax.plot([q * 100 for q in qs], [nakamoto(q, k) * 100 for q in qs],
            "--", color=C[i], lw=1.2, alpha=0.8, label=f"Nakamoto, k = {k}")
ax.axvline(50, color=TXT2, lw=1, ls=":")
ax.text(51, 3, "50 %", color=TXT2, fontsize=9)
ax.set_xlim(10, 80)
ax.set_ylim(-3, 105)
ax.set_xlabel("Theoretical share of the attacker's mining power (%)")
ax.set_ylabel("Successful attacks (%)")
ax.set_title(f"51 % attack: success rate ({n_seeds} seeds per point)", loc="left")
ax.legend(ncol=3, fontsize=8, loc="upper center", bbox_to_anchor=(0.5, -0.17))
save(fig, "exp6_success.png")

# ======================= exp5: basic attacks =======================
e = pd.read_csv("exp5.csv")
e["attackers"] = e.byzantine.apply(lambda b: 0 if b == "[]" else b.count(",") + 1)
# byzantine nodes run no client: compare throughput per honest client, not raw throughput
e["tx_per_client"] = e.throughput / (e.nodes - e.attackers)
ctrl = e[e.attackers == 0].groupby("nodes").tx_per_client.mean()   # control runs (no attack)
e = e[e.attackers > 0]
confs = sorted({(n, a) for n, a in zip(e.nodes, e.attackers)})
labels = [f"N = {n}\n{a} attacker{'s' if a > 1 else ''}" for n, a in confs]
X = range(len(confs))


def sel(n, a):
    return e[(e.nodes == n) & (e.attackers == a)]


fig, axes = plt.subplots(1, 3, figsize=(14.5, 4.2))

# (a) every honest node rejects every forged tx / invalid block?
ax = axes[0]
for i, (col, lab, c) in enumerate([("rej_sig_pct", "forged txs", C[0]),
                                   ("rej_pow_pct", "invalid PoW blocks", C[2])]):
    m = [sel(*k)[col].mean() for k in confs]
    sd = [sel(*k)[col].std() for k in confs]
    xs = [x + (i - 0.5) * 0.36 for x in X]
    ax.bar(xs, m, width=0.34, color=c, label=lab, yerr=sd, capsize=3,
           error_kw={"elinewidth": 1, "ecolor": TXT2})
    for x, v in zip(xs, m):
        ax.text(x, 3, f"{v:.0f}", ha="center", fontsize=8, color="white")
ax.set_xticks(X, labels, fontsize=8)
ax.set_ylim(0, 112)
ax.set_ylabel("Rejected by every honest node (%)")
ax.set_title("(a) Rejection of invalid content", loc="left")
ax.legend(fontsize=8, ncol=2, loc="upper center", bbox_to_anchor=(0.5, -0.2))

# (b) fate of the double spends: how many of the two versions end in the chain?
ax = axes[1]
fates = [("ds_one", "exactly one version", C[2]), ("ds_none", "none (yet)", "#9c9c9c"),
         ("ds_both", "both versions", "#ec4647")]
tot = [sel(*k)[[f for f, _, _ in fates]].sum().sum() for k in confs]
bottom = [0.0] * len(confs)
for col, lab, c in fates:
    v = [100 * sel(*k)[col].sum() / t if t else 0 for k, t in zip(confs, tot)]
    ax.bar(X, v, bottom=bottom, width=0.55, color=c, label=lab, edgecolor="white", linewidth=1)
    bottom = [b + x for b, x in zip(bottom, v)]
for x, t in zip(X, tot):
    ax.text(x, 102, f"n = {t}", ha="center", fontsize=8, color=TXT2)
ax.set_xticks(X, labels, fontsize=8)
ax.set_ylim(0, 112)
ax.set_ylabel("Double spends (%)")
ax.set_title("(b) Outcome of double spends", loc="left")
ax.legend(fontsize=8, ncol=3, loc="upper center", bbox_to_anchor=(0.5, -0.2))

# (c) impact on honest nodes: throughput per honest client, vs attack period
ax = axes[2]
for i, (t, lab) in enumerate([(500, "1 attack / 500 ms"), (100, "1 attack / 100 ms")]):
    m = [sel(*k)[sel(*k).time_attack == t].tx_per_client.mean() for k in confs]
    sd = [sel(*k)[sel(*k).time_attack == t].tx_per_client.std() for k in confs]
    xs = [x + (i - 0.5) * 0.36 for x in X]
    ax.bar(xs, m, width=0.34, color=C[i], label=lab, yerr=sd, capsize=3,
           error_kw={"elinewidth": 1, "ecolor": TXT2})
for x, (n, _) in zip(X, confs):
    ax.hlines(ctrl[n], x - 0.42, x + 0.42, colors="#191919", linestyles="--", lw=1.2,
              label="no attacker" if x == 0 else None)
ax.set_xticks(X, labels, fontsize=8)
ax.set_ylabel("Confirmed tx/s per honest client")
ax.set_title("(c) Impact on honest throughput", loc="left")
ax.legend(fontsize=8, ncol=3, loc="upper center", bbox_to_anchor=(0.5, -0.2))

fig.suptitle(f"Basic Byzantine attacks (mean ± std, {e.seed.nunique()} seeds)", x=0.01, ha="left")
save(fig, "exp5_attacks.png")

# ======================= Text summary (for the report) =======================
print("\nexp6 - success (%) by theoretical share and k:")
print(rate.round(0))
print("exp6 - total tokens:", sorted(d.total_tokens.unique()))
print("\nexp5 - per configuration (mean over seeds and attack periods):")
print(e.groupby(["nodes", "attackers", "time_attack"])[
    ["atk_total", "rej_sig_pct", "rej_pow_pct", "ds_one", "ds_none", "ds_both", "tx_per_client", "fork_rate"]
].mean().round(1).to_string())
print("control (no attacker) tx/s per client:", ctrl.round(2).to_dict())