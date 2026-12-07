"""GRANULAR lab: turn results/*.csv (from the granular-lab subcommands) into SVG plots in results/plots/.
No dependencies beyond the standard library (same plotter as tape_lab)."""
import csv, math, os

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, "results"); OUT = os.path.join(RES, "plots")
COLORS = ["#2a78c2", "#d9822b", "#3a9a5b", "#b8408a", "#6b6b6b"]

def load(name):
    with open(os.path.join(RES, name)) as f:
        r = list(csv.reader(f)); return r[0], [[float(v) for v in row] for row in r[1:]]

def svg(name, title, xlabel, ylabel, series, xlog=False, xr=None, yr=None, points=None):
    W, H, L, R, T, B = 760, 440, 70, 180, 40, 55
    xs = [x for _, pts in series for x, _ in pts] + ([p[0] for p in points[1]] if points else [])
    ys = [y for _, pts in series for _, y in pts] + ([p[1] for p in points[1]] if points else [])
    x0, x1 = xr or (min(xs), max(xs)); y0, y1 = yr or (min(ys), max(ys))
    fx = (lambda x: math.log10(x)) if xlog else (lambda x: x)
    X = lambda x: L + (fx(x) - fx(x0)) / (fx(x1) - fx(x0)) * (W - L - R)
    Y = lambda y: T + (1 - (min(max(y, y0), y1) - y0) / (y1 - y0)) * (H - T - B)
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="sans-serif" font-size="12">',
         f'<rect width="{W}" height="{H}" fill="#fcfbf7"/>', f'<text x="{L}" y="24" font-size="15" font-weight="bold">{title}</text>']
    # grid
    if xlog:
        d = 10 ** math.floor(math.log10(x0))
        while d <= x1:
            for m in (1, 2, 5):
                v = d * m
                if x0 <= v <= x1:
                    o.append(f'<line x1="{X(v):.1f}" y1="{T}" x2="{X(v):.1f}" y2="{H-B}" stroke="#ddd"/>')
                    o.append(f'<text x="{X(v):.1f}" y="{H-B+16}" text-anchor="middle">{v:g}</text>')
            d *= 10
    else:
        st = (x1 - x0) / 8
        for i in range(9):
            v = x0 + i * st
            o.append(f'<line x1="{X(v):.1f}" y1="{T}" x2="{X(v):.1f}" y2="{H-B}" stroke="#ddd"/><text x="{X(v):.1f}" y="{H-B+16}" text-anchor="middle">{v:g}</text>')
    for i in range(9):
        v = y0 + i * (y1 - y0) / 8
        o.append(f'<line x1="{L}" y1="{Y(v):.1f}" x2="{W-R}" y2="{Y(v):.1f}" stroke="#ddd"/><text x="{L-6}" y="{Y(v)+4:.1f}" text-anchor="end">{v:.3g}</text>')
    o.append(f'<text x="{(L+W-R)/2}" y="{H-12}" text-anchor="middle">{xlabel}</text>')
    o.append(f'<text x="16" y="{(T+H-B)/2}" transform="rotate(-90 16 {(T+H-B)/2})" text-anchor="middle">{ylabel}</text>')
    for i, (lab, pts) in enumerate(series):
        c = COLORS[i % len(COLORS)]
        path = " ".join(f'{"M" if j == 0 else "L"}{X(x):.1f},{Y(y):.1f}' for j, (x, y) in enumerate(pts) if x0 <= x <= x1)
        o.append(f'<path d="{path}" fill="none" stroke="{c}" stroke-width="2"/>')
        o.append(f'<line x1="{W-R+14}" y1="{T+14+i*20}" x2="{W-R+34}" y2="{T+14+i*20}" stroke="{c}" stroke-width="3"/><text x="{W-R+40}" y="{T+18+i*20}">{lab}</text>')
    if points:
        lab, pts = points
        for x, y in pts: o.append(f'<circle cx="{X(x):.1f}" cy="{Y(y):.1f}" r="4" fill="none" stroke="#111" stroke-width="1.5"/>')
        o.append(f'<circle cx="{W-R+24}" cy="{T+14+len(series)*20}" r="4" fill="none" stroke="#111"/><text x="{W-R+40}" y="{T+18+len(series)*20}">{lab}</text>')
    o.append("</svg>")
    open(os.path.join(OUT, name), "w").write("\n".join(o))


os.makedirs(OUT, exist_ok=True)
def rows(name): return load(name)[1]


# 1. the old engine: grain clock rounding, and the comb a frozen playhead makes of a held note
r = rows("classic_clock.csv")
svg("classic_clock_error.svg", "CLASSIC: spawn-clock rate error (interval rounded to whole samples)", "requested density (Hz)", "cents", [("error", [(x[0], x[3]) for x in r])], xr=(20, 1000), yr=(-20, 2), xlog=True)
r = rows("classic_interference.csv")
svg("classic_interference.svg", "CLASSIC: level of a held 440 Hz note vs grain density (sine source, playhead frozen)", "density (Hz)", "440 Hz amplitude (dB)", [("440 Hz line", [(x[0], max(x[1], -80)) for x in r])], xr=(150, 260), yr=(-80, 0))
# 2. QUANTA: pitch error and periodicity across the keyboard
r = rows("q_pitch.csv")
roots = sorted(set(x[0] for x in r))
svg("q_pitch_error.svg", "QUANTA locked clock: pitch error over the keyboard (sample TIME 0)", "MIDI note", "cents", [(f"root {x:.0f} Hz", [(y[2], y[3]) for y in r if y[0] == x and y[1] == 0]) for x in roots], xr=(28, 96), yr=(-3, 3))
svg("q_pitch_error_moving.svg", "QUANTA locked clock: pitch error with the playhead moving (TIME 1)", "MIDI note", "cents", [(f"root {x:.0f} Hz", [(y[2], y[3]) for y in r if y[0] == x and y[1] == 1]) for x in roots], xr=(28, 96), yr=(-20, 20))
# 3. the density travel
r = rows("q_density.csv")
svg("q_density_periodicity.svg", "QUANTA DENS travel at a held A3: periodicity at the key (1 = a locked tone)", "DENS (0 sparse ... 1 locked)", "autocorrelation peak", [("periodicity", [(x[0], x[3]) for x in r])], xr=(0, 1), yr=(0, 1))
svg("q_density_overlap.svg", "QUANTA DENS travel: grain rate and overlap", "DENS", "grains sounding at once", [("overlap", [(x[0], x[2]) for x in r])], xr=(0, 1), yr=(0, 3))
# 4. windows
r = rows("q_windows.csv")
svg("q_windows_leakage.svg", "Window functions: harmonics created from a pure sine grain train (dB re fundamental)", "window table id", "dB", [("H2", [(x[0], x[1]) for x in r]), ("H3", [(x[0], x[2]) for x in r]), ("H5", [(x[0], x[3]) for x in r])], xr=(0, 21), yr=(-95, 0))
# 5. level
r = rows("q_level.csv")
for root, nm in ((57, "pad"), (52, "vowel"), (60, "drums"), (63, "noisy")):
    pass
svg("q_level_dens.svg", "QUANTA level vs DENS (GRAIN 0.4, chaos 0, re the normalised source RMS)", "DENS", "dB", [(nm, [(x[1], x[4]) for x in r if x[0] == root and x[2] == 0.4 and x[3] == 0]) for root, nm in ((57, "pad"), (52, "vowel"), (60, "drums"), (63, "noisy"))], xr=(0.2, 1), yr=(-30, 10))
print("plots written to", OUT)
