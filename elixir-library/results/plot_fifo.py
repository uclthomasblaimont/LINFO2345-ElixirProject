#!/usr/bin/env python3
"""Generate fifo figures as vector PDFs (Python 3, pandas, matplotlib)."""
import argparse
from pathlib import Path
from zipfile import ZipFile
import pandas as pd
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.ticker import FixedLocator

MODES = {'Non-FIFO': 'resultsGossipTuning', 'FIFO': 'resultsFIFO'}
KEYS = ['seed','nodes','max_size','difficulty','fanout','loss','space','crashes','htl','ae_period','running_time']
METRICS = {'survivor_reached_pct':'Surviving nodes reached (%)', 'spread_ms':'Spread latency (ms)', 'duplicates_per_tx':'Duplicate receptions per transaction', 'throughput':'Throughput (tx/s)', 'included_pct':'Inclusion rate (%)', 'inclusion_ms':'Inclusion latency (ms)'}
EXPECTED = {1: 30, 3: 48, 4: 27}

def load(path):
    data = {}
    for mode, folder in MODES.items():
        for i, count in EXPECTED.items():
            member = f'{folder}/exp{i}.csv'
            if path.is_dir():
                d = pd.read_csv(path / member)
            else:
                with ZipFile(path) as z:
                    with z.open(member) as f:
                        d = pd.read_csv(f)
            assert len(d)==count and not d.duplicated(KEYS).any(), (mode,i,'row count or duplicates')
            assert (d.reported == d.nodes-d.crashed).all(), (mode,i,'incomplete state')
            assert set(d.seed)=={1,2,3} and (d.running_time==10000).all()
            assert d.groupby(KEYS[1:]).size().eq(3).all()
            data[mode,i] = d
    if len(MODES) == 2:
        for i in EXPECTED:
            a,b = (data[m,i].sort_values(KEYS)[KEYS].reset_index(drop=True) for m in MODES)
            pd.testing.assert_frame_equal(a,b)
    return data

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('source', type=Path, help='resultsExperiments.zip or its extracted parent directory')
    p.add_argument('--out',type=Path,default=Path('figures'))
    args=p.parse_args(); out=args.out;out.mkdir(parents=True,exist_ok=True)
    data=load(args.source)
    plt.rcParams.update({'font.size':10,'axes.labelsize':11,'axes.titlesize':11,'legend.fontsize':9,'pdf.fonttype':42,'axes.spines.top':False,'axes.spines.right':False,'figure.dpi':150})
    def plot(name, frame, x, group, metric, xlabel, legend_title, title):
        fig,ax=plt.subplots(figsize=(6.3,3.8),layout='constrained')
        ticks=sorted(frame[x].unique())
        for j,(key, sub) in enumerate(frame.groupby(group,sort=False)):
            s=sub.groupby(x)[metric].agg(['mean','std','count']).sort_index()
            assert s['count'].eq(3).all(), (name,key,s)
            label=(str(key)+'%') if group=='loss' else (f'HTL = {key}' if group=='htl' else str(key))
            ax.errorbar(s.index,s['mean'],yerr=s['std'],marker=['o','s','^','D'][j%4],linestyle=['-','--','-.',':'][j%4],linewidth=1.6,markersize=4.5,capsize=3,label=label)
        ax.set(xlabel=xlabel,ylabel=METRICS[metric],title=title)
        ax.xaxis.set_major_locator(FixedLocator(ticks))
        ax.grid(axis='y',alpha=.25,linewidth=.7)
        if metric=='survivor_reached_pct':
            # Zoom in on the measured range; keep all whiskers visible.
            lo,hi=ax.get_ylim()
            ax.set_ylim(bottom=max(0,lo-.20*(hi-lo)),top=max(100.05,hi))
        elif metric.endswith('pct'):
            ax.set_ylim(bottom=min(0,ax.get_ylim()[0]),top=max(100,ax.get_ylim()[1]))
        else: ax.set_ylim(bottom=min(0,ax.get_ylim()[0]))
        ax.legend(title=legend_title,loc='lower right' if metric=='survivor_reached_pct' else 'best',frameon=True,framealpha=.9)
        fig.savefig(out/f'{name}.pdf')
        plt.close(fig)
    def combined(i):
        return pd.concat([data[m,i].assign(mode=m) for m in MODES],ignore_index=True)
    d=combined(3);d=d[d.fanout==3]
    for metric,short in [('throughput','throughput'),('included_pct','inclusion_rate'),('inclusion_ms','inclusion_latency')]:
        plot(f'fifo_loss_{short}',d,'loss','mode',metric,'Message loss (%)',None,'FIFO comparison (fanout = 3)')
    d=combined(1);d=d[(d.max_size==10)&(d.difficulty==8)]
    for metric,short in [('throughput','throughput'),('included_pct','inclusion_rate')]:
        plot(f'fifo_nodes_{short}',d,'nodes','mode',metric,'Number of nodes',None,'FIFO comparison (no loss)')
    d=combined(4);d=d[d.loss==40]
    for metric,short in [('throughput','throughput'),('inclusion_ms','inclusion_latency')]:
        plot(f'fifo_crash_{short}',d,'crashes','mode',metric,'Number of configured crashes',None,'FIFO comparison (40% loss)')
    print('Generated 7 PDF figures in', out)

if __name__ == '__main__':
    main()
