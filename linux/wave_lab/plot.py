"""WAVE lab: turn results/*.csv (from the wave-lab subcommands) into SVG plots in results/plots/.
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

def heat(name, title, data, cols, scans):
    """scan (x) × harmonic (y) map of harmonic level in dB (white = −80 dB … dark = loudest)."""
    W, H, L, T = 760, 420, 60, 40
    cw, ch = (W - L - 20) / len(scans), (H - T - 50) / cols
    o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="sans-serif" font-size="12">',
         f'<rect width="{W}" height="{H}" fill="#fcfbf7"/>', f'<text x="{L}" y="24" font-size="15" font-weight="bold">{title}</text>']
    for xi, row in enumerate(data):
        for k in range(cols):
            v = max(-80, min(0, row[k] - max(row[:cols])))            # dB re the loudest harmonic in this frame
            a = (v + 80) / 80
            o.append(f'<rect x="{L + xi * cw:.1f}" y="{T + (cols - 1 - k) * ch:.1f}" width="{cw + 0.4:.1f}" height="{ch + 0.4:.1f}" fill="rgb({int(255 - 215 * a)},{int(255 - 180 * a)},{int(255 - 120 * a)})"/>')
    for k in (1, 8, 16, 24, 32, 40, 48):
        o.append(f'<text x="{L - 6}" y="{T + (cols - k + 0.7) * ch:.1f}" text-anchor="end">{k}</text>')
    for j in range(5):
        o.append(f'<text x="{L + j * (W - L - 20) / 4:.1f}" y="{H - 28}" text-anchor="middle">{j * 25}%</text>')
    o.append(f'<text x="{(L + W) / 2}" y="{H - 8}" text-anchor="middle">scan position</text>')
    o.append(f'<text x="14" y="{(T + H) / 2}" transform="rotate(-90 14 {(T + H) / 2})" text-anchor="middle">harmonic number</text>')
    o.append("</svg>")
    open(os.path.join(OUT, name), "w").write("\n".join(o))

# 1. brightness vs pitch: the old octave-band bank vs the new crossfaded mips (flat-spectrum table = worst case for brightness steps)
for tab in ("flat64", "flat400"):
    hdr, r = load(f"mip_{tab}.csv")
    names = [h[:-4] for h in hdr[1::2][:]]
    pick = [0, 4, 7]       # OLD, NEW 2/oct zone 0.5, NEW 4/oct zone 0.5
    series = [(names[k].replace("octave bands", "octave bands").strip(), [(row[0], row[1 + 2 * k]) for row in r]) for k in pick]
    svg(f"brightness_vs_pitch_{tab}.svg", f"Brightness vs ideal, flat-spectrum table ({tab})", "note frequency (Hz)", "centroid error re ideal (dB)", series, xlog=True, xr=(24, 8000), yr=(-8, 2))
    series = [(names[k].strip(), [(row[0], row[2 + 2 * k]) for row in r]) for k in pick]
    svg(f"alias_vs_pitch_{tab}.svg", f"Inharmonic (alias) energy vs pitch ({tab})", "note frequency (Hz)", "dB re total", series, xlog=True, xr=(24, 8000), yr=(-100, -20))

# 2. loudness / centroid along a scan: classic vs new, for the tables where it matters
for nm in ("13_Sync", "9_PWM", "3_Hollow_Square", "12_Growl", "4_Vocal"):
    try:
        ro, rn = rows(f"scan_{nm}_old.csv"), rows(f"scan_{nm}_new.csv")
    except FileNotFoundError:
        continue
    lab = nm.split("_", 1)[1].replace("_", " ")
    svg(f"scan_loudness_{nm}.svg", f"Loudness along the scan: {lab} (220 Hz, K-weighted)", "scan position", "dB", [("classic", [(a[0], a[1] - ro[0][1]) for a in ro]), ("new", [(a[0], a[1] - rn[0][1]) for a in rn])], xr=(0, 1), yr=(-10, 4))
    svg(f"scan_centroid_{nm}.svg", f"Spectral centroid along the scan: {lab}", "scan position", "centroid (Hz)", [("classic", [(a[0], a[2]) for a in ro]), ("new", [(a[0], a[2]) for a in rn])], xr=(0, 1))

# 3. position smoothing: modulation gain at the LFO rate for each smoothing time
r = rows("mod_smoothing.csv")
taus = sorted(set(x[0] for x in r))
svg("smoothing_gain.svg", "LFO on SCAN at 60 Hz pushes: recovered depth vs LFO rate", "LFO rate (Hz)", "dB re ideal", [(f"τ {t:g} ms", [(x[1], x[2]) for x in r if x[0] == t]) for t in taus], xlog=True, xr=(0.5, 20), yr=(-16, 2))
svg("smoothing_stair.svg", "Staircase left by the 60 Hz pushes (1 = a full step)", "LFO rate (Hz)", "stair", [(f"τ {t:g} ms", [(x[1], x[4]) for x in r if x[0] == t]) for t in taus], xlog=True, xr=(0.5, 20), yr=(0, 1))

# 4. the factory set: harmonic level over the scan
try:
    hdr, r = load("waveset_heat.csv")
    names = {17: "Silk", 18: "Glass Harp", 19: "Liquid Vowel", 20: "Hollow Reed", 21: "Choir Stack", 22: "Brass Swell", 23: "Bell Strike",
             24: "Digital Comb", 25: "Alien Bloom", 26: "Sub Drone", 27: "Crystal Notch", 28: "Air Shimmer"}
    for tid, nm in names.items():
        data = [x[2:] for x in r if int(x[0]) == tid][::2]
        heat(f"wave_{tid}_{nm.replace(' ', '_')}.svg", f"{tid} {nm}: harmonic level over the scan (dB re loudest)", data, 48, data)
except FileNotFoundError:
    pass
print("plots written to", OUT)
