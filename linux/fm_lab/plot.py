"""FM lab: turn results/*.csv (from the fm-lab subcommands) into SVG plots in results/plots/.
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

# 1. envelopes: how the spectrum moves through a note (centroid), CLASSIC vs PRISM
for nm in ("EP", "bell", "bass"):
    a, b = rows(f"env_{nm}_model0.csv"), rows(f"env_{nm}_model1.csv")
    svg(f"env_{nm}_centroid.svg", f"{nm}: spectral centroid through a 1 s note, then release", "seconds", "centroid Hz",
        [("CLASSIC", [(r[0], r[2]) for r in a if r[1] > -90]), ("PRISM", [(r[0], r[2]) for r in b if r[1] > -90])], xr=(0, 2.5), yr=(0, max(r[2] for r in a + b) * 1.05))
    svg(f"env_{nm}_level.svg", f"{nm}: level through a 1 s note, then release", "seconds", "dB",
        [("CLASSIC", [(r[0], r[1]) for r in a]), ("PRISM", [(r[0], r[1]) for r in b])], xr=(0, 2.5), yr=(-90, 0))
# 2. velocity
a, b = rows("velocity_model0.csv"), rows("velocity_model1.csv")
svg("velocity_brightness.svg", "Electric piano C4: spectral centroid vs velocity", "velocity", "centroid Hz",
    [("CLASSIC", [(r[0], r[2]) for r in a]), ("PRISM (TOUCH 60)", [(r[0], r[2]) for r in b])], xr=(0.1, 1.0), yr=(0, 600))
svg("velocity_level.svg", "Electric piano C4: level vs velocity", "velocity", "dB rms",
    [("CLASSIC", [(r[0], r[1]) for r in a]), ("PRISM", [(r[0], r[1]) for r in b])], xr=(0.1, 1.0), yr=(-32, 0))
# 3. fold-back
a, b = rows("alias_model0.csv"), rows("alias_model1.csv")
svg("fold_vs_pitch.svg", "Fold-back vs pitch: PAIRS, ratio 3, index 4.1 rad (all sidebands)", "note Hz", "non-partial energy dB re total",
    [("CLASSIC", [(r[2], max(r[3], -150)) for r in a if r[0] == 1 and r[1] > 1]), ("PRISM", [(r[2], max(r[3], -150)) for r in b if r[0] == 1 and r[1] > 1])], xlog=True, xr=(250, 3000), yr=(-150, 0))
svg("brightness_vs_pitch.svg", "Brightness kept vs pitch (PAIRS r3): centroid / ideal 192 kHz centroid", "note Hz", "%",
    [("CLASSIC", [(r[2], r[5]) for r in a if r[0] == 1 and r[1] > 1]), ("PRISM", [(r[2], r[5]) for r in b if r[0] == 1 and r[1] > 1])], xlog=True, xr=(250, 3000), yr=(0, 140))
def chain(rs): return [(r[1] * 100 + (r[2] > 600) * 1000 + (r[2] > 300) * 0, max(r[3], -150)) for r in rs if r[0] == 3 and r[1] > 0]
svg("fold_cascade.svg", "Fold-back, three-deep cascade (CHAIN 2/3/1): three pitches × three index levels", "case (index 0.2 | 0.4 | 0.6 ; C3 | C4 | E5)", "dB",
    [("CLASSIC", [(i, max(r[3], -150)) for i, r in enumerate([q for q in a if q[0] == 3])]), ("PRISM", [(i, max(r[3], -150)) for i, r in enumerate([q for q in b if q[0] == 3])])], xr=(0, 8), yr=(-150, 0))
# 4. feedback progression
fa, fb = rows("feedback_model0.csv"), rows("feedback_model1.csv")
svg("feedback_h2.svg", "Self-feedback: 2nd harmonic (re fundamental scale) vs FDBK knob", "FDBK knob %", "H2 amplitude",
    [("CLASSIC", [(r[0], r[4]) for r in fa]), ("PRISM", [(r[0], r[4]) for r in fb])], xr=(10, 100), yr=(0, 0.4))
svg("feedback_beta.svg", "Self-feedback: index β (radians) per FDBK knob", "FDBK knob %", "rad",
    [("CLASSIC (max 1.73 rad)", [(r[0], r[1]) for r in fa]), ("PRISM (chaos from 2.1 rad ≈ 85 %)", [(r[0], r[1]) for r in fb])], xr=(10, 100), yr=(0, 3))
print("plots in", OUT)
