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
e = e[e.byzantine != "[]"]           # the control run has no attack
confs = list(dict.fromkeys(e.byzantine))
types = [("atk_forged", "forged tx"), ("atk_double", "double spend"),
         ("atk_invalid_block", "invalid PoW block")]
mean = e.groupby("byzantine", sort=False)[[t for t, _ in types]].mean().loc[confs]

fig, axes = plt.subplots(1, 2, figsize=(8, 3.6), gridspec_kw={"width_ratios": [3, 2]})
ax = axes[0]
w = 0.25
for i, (col, lab) in enumerate(types):
    xs = [j + (i - 1) * w for j in range(len(confs))]
    ax.bar(xs, mean[col], width=w - 0.02, color=C[i], label=lab)
    for x, v in zip(xs, mean[col]):
        ax.text(x, v + 0.2, f"{v:.1f}", ha="center", fontsize=8, color=TXT2)
ax.set_xticks(range(len(confs)), [f"attackers {c}" for c in confs])
ax.set_ylabel("Attacks sent (mean per run)")
ax.set_title("Attacks sent by type", loc="left")
ax.legend(fontsize=8)

ax = axes[1]
rej = e.groupby("byzantine", sort=False)[["rej_sig_pct", "rej_pow_pct"]].mean().loc[confs]
for i, (col, lab, c) in enumerate([("rej_sig_pct", "forged txs", C[0]),
                                   ("rej_pow_pct", "invalid blocks", C[2])]):
    xs = [j + (i - 0.5) * 0.35 for j in range(len(confs))]
    ax.bar(xs, rej[col], width=0.33, color=c, label=lab)
    for x, v in zip(xs, rej[col]):
        ax.text(x, v + 1, f"{v:.0f} %", ha="center", fontsize=8, color=TXT2)
ax.set_xticks(range(len(confs)), confs)
ax.set_ylim(0, 115)
ax.set_ylabel("Rejected by every honest node (%)")
ax.set_title("Rejection rate", loc="left")
ax.legend(fontsize=8, loc="lower right")
save(fig, "exp5_attacks.png")

# ======================= Text summary (for the report) =======================
print("\nexp6 - success (%) by theoretical share and k:")
print(rate.round(0))
print("exp6 - total tokens:", sorted(d.total_tokens.unique()))
print("\nexp5 - mean rejection rates (%):")
print(rej.round(1))