"""SR-1 tape lab: turn results/*.csv (from `tape-lab measure results`) into SVG plots in results/plots/.
No dependencies beyond the standard library."""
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
# THD3 vs level with the SM911 data
s15 = load("thd_1k_15.csv")[1]; s30 = load("thd_1k_30.csv")[1]
lg = lambda v: math.log10(max(v, 1e-4))
svg("thd3_vs_level.svg", "Third harmonic vs tape level, 1 kHz (log scale: 1 = 10 %)", "tape level, dB re reference (0 VU)", "log10(H3 %)",
    [("SR-1 15 ips", [(r[0], lg(r[3])) for r in s15]), ("SR-1 30 ips", [(r[0], lg(r[3])) for r in s30])],
    xr=(-20, 20), yr=(-4, 1.5), points=("SM911 data", [(0, lg(.1)), (4, lg(.25)), (9, lg(1)), (12.5, lg(3)), (0, lg(.04)), (4, lg(.17)), (10, lg(1)), (13, lg(3))]))
for sp in (15, 30):
    h, rows = load(f"response_{sp}.csv")
    svg(f"response_{sp}.svg", f"Frequency response, {sp} ips (re 1 kHz)", "Hz", "dB",
        [(lab, [(r[0], r[i + 1]) for r in rows]) for i, lab in enumerate(["DRIVE 0 (−20 dB)", "DRIVE 0.4 (−20 dB)", "DRIVE 1 (−20 dB)", "+10 dB tape level"])],
        xlog=True, xr=(12, 22000), yr=(-12, 3))
    h, rows = load(f"compression_{sp}.csv")
    svg(f"compression_{sp}.svg", f"Gain of the fundamental vs tape level, {sp} ips", "tape level, dB re reference", "gain, dB",
        [(lab, [(r[0], r[i + 1] - rows[0][i + 1]) for r in rows]) for i, lab in enumerate(["40 Hz", "100 Hz", "1 kHz", "10 kHz", "16 kHz"])],
        xr=(-10, 20), yr=(-13, 1))
    h, rows = load(f"flutter_{sp}.csv")
    svg(f"flutter_{sp}.svg", f"Speed deviation over 10 s, {sp} ips", "seconds", "%", [("deviation", [(r[0], r[1]) for r in rows if r[0] <= 10])], xr=(0, 10), yr=(-0.05, 0.05))
n15 = load("noise_15.csv")[1]; n30 = load("noise_30.csv")[1]
svg("noise.svg", "Tape hiss, third-octave bands (DRIVE 0.4)", "Hz", "dB re reference level", [("15 ips", [(r[0], r[1]) for r in n15]), ("30 ips", [(r[0], r[1]) for r in n30])],
    xlog=True, xr=(40, 20000), yr=(-110, -55))
print("plots in", OUT)
