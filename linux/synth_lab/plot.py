"""Synth lab: turn results/*.csv (from the synth-lab subcommands) into SVG plots in results/plots/.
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

# 1. Moog saw signature: measured Voyager harmonics vs the analog VCO vs a textbook saw (0 dB)
h = rows("moogsaw_harmonics.csv")
voy = lambda f0: [(r[1], r[3]) for r in h if abs(r[0] - f0) < 1 and r[1] <= 40]
an = rows("osc_analog_saw110_harmonics.csv")
svg("saw_signature.svg", "Sawtooth harmonics re a textbook 1/k saw (fundamental-normalised)", "harmonic number", "dB",
    [("Voyager VCO @ 98 Hz (measured)", voy(98.10)), ("Voyager VCO @ 220 Hz (measured)", voy(220.62)), ("ANALOG voice VCO @ 110 Hz", [(r[0], r[1]) for r in an]),
     ("textbook saw / CLASSIC low harmonics", [(1, 0), (40, 0)])], xr=(1, 40), yr=(-8, 2))
# 2. HF droop
d = rows("moogsaw_droop.csv")
svg("vco_droop.svg", "Moog VCO output droop: measured vs the 2nd-order 9.4 kHz model", "Hz", "dB",
    [("model (2nd-order, 9.4 kHz)", [(f, -10 * math.log10(1 + (f / 9400) ** 4)) for f in range(1000, 16500, 250)])],
    xlog=True, xr=(1000, 16000), yr=(-12, 1), points=("measured (Voyager harmonics)", [(r[0], r[1]) for r in d]))
# 3. spectra of a 110 Hz saw
sc = rows("osc_spectrum_saw110_classic.csv"); sa = rows("osc_spectrum_saw110_analog.csv")
svg("saw110_spectrum.svg", "110 Hz sawtooth spectrum (oscillator only)", "Hz", "dB", [("CLASSIC mip table", [(r[0], r[1]) for r in sc]), ("ANALOG VCO", [(r[0], r[1]) for r in sa])],
    xlog=True, xr=(50, 24000), yr=(-140, 0))
# 4. aliasing
a = rows("osc_alias.csv")
for t, nm in enumerate(["SAW", "SQR", "TRI"]):
    svg(f"alias_{nm.lower()}.svg", f"{nm}: non-harmonic energy re total (aliasing), and where brightness stops", "fundamental Hz", "dB",
        [("CLASSIC alias", [(r[1], r[2]) for r in a if r[0] == t]), ("ANALOG alias", [(r[1], r[5]) for r in a if r[0] == t])], xlog=True, xr=(40, 5100), yr=(-110, -50))
    svg(f"brightness_{nm.lower()}.svg", f"{nm}: highest harmonic within 20 dB of the ideal envelope", "fundamental Hz", "Hz",
        [("CLASSIC", [(r[1], r[4]) for r in a if r[0] == t]), ("ANALOG", [(r[1], r[7]) for r in a if r[0] == t])], xlog=True, xr=(40, 5100), yr=(0, 21000))
# 5. ladder candidates, small signal k = 3.6
lr = rows("ladder_response_k3.6.csv")
for fc in (1000, 8000):
    svg(f"ladder_response_{fc}.svg", f"Ladder small-signal response, fc {fc} Hz, k 3.6: candidates vs analog prototype", "Hz", "dB",
        [(lab, [(r[1], r[i]) for r in lr if r[0] == fc]) for lab, i in [("analog prototype", 2), ("A Huovilainen 2x", 3), ("B ZDF 2x (chosen)", 4), ("B ZDF 1x", 5)]],
        xlog=True, xr=(20, 16000), yr=(-40, 20))
so = rows("ladder_selfosc.csv")
svg("ladder_selfosc.svg", "Self-oscillation pitch re cutoff, k 4.4 (all models)", "cutoff Hz", "cents",
    [(lab, [(r[0], r[i]) for r in so if r[0] > 60]) for lab, i in [("A Huovilainen 2x", 1), ("B ZDF 2x (chosen)", 2), ("B ZDF 1x", 3), ("C Newton 8x (reference)", 4)]],
    xlog=True, xr=(100, 16000), yr=(-60, 10))
th = rows("ladder_thd.csv")
for fc, k in ((1000, 0), (500, 3)):
    svg(f"ladder_thd_{fc}.svg", f"Ladder THD vs input level (110 Hz, fc {fc} Hz, k {k})", "input, 2·Vt units", "THD %",
        [(lab, [(r[2], r[i]) for r in th if r[0] == fc and r[1] == k]) for lab, i in [("A Huovilainen 2x", 3), ("B ZDF 2x (chosen)", 4), ("C Newton 8x (reference)", 5)]],
        xlog=True, xr=(0.05, 8), yr=(0, 30))
fl = rows("filter_level.csv")
for k in (0.0, 2.0, 3.5):
    svg(f"filter_vs_level_k{k:g}.svg", f"Production ladder, fc 1 kHz, k {k:g}: response vs input level", "Hz", "dB",
        [(lab, [(r[1], r[i]) for r in fl if r[0] == k]) for lab, i in [("input 0.05", 2), ("input 1", 3), ("input 3", 4)]], xlog=True, xr=(50, 12000), yr=(-45, 6))
# 6. DRIVE
dv = rows("voice_drive.csv")
for cut, res in ((58, 0), (43, 55)):
    svg(f"drive_thd_{cut}.svg", f"DRIVE: THD of a 110 Hz sine VCO (cutoff knob {cut}, RESO {res} %)", "DRIVE %", "THD %",
        [(lab, [(r[2] * 100, r[4]) for r in dv if r[0] == cut and r[1] == res and r[3] == p]) for lab, p in [("one VCO", 0), ("VCO pair", 1)]], xr=(0, 100), yr=(0, 30))
    svg(f"drive_level_{cut}.svg", f"DRIVE: output level (cutoff knob {cut}, RESO {res} %)", "DRIVE %", "dBFS rms",
        [(lab, [(r[2] * 100, r[6]) for r in dv if r[0] == cut and r[1] == res and r[3] == p]) for lab, p in [("one VCO", 0), ("VCO pair", 1)]], xr=(0, 100), yr=(-30, 0))
# 7. contours
ev = rows("voice_envelopes.csv")
svg("amp_contour.svg", "Loudness contour, ATTACK 20 / DECAY 30 / SUSTAIN 40 / RELEASE 30, gate 0.9 s", "seconds", "level",
    [("CLASSIC", [(r[1], r[2]) for r in ev if r[0] == 0]), ("ANALOG", [(r[1], r[2]) for r in ev if r[0] == 1])], xr=(0, 1.8), yr=(0, 1.05))
fc = rows("voice_filter_contour.csv")
svg("filter_contour.svg", "Filter contour, ENV −3.3 oct, DECAY 0.5 s", "seconds", "octaves re CUT",
    [("CLASSIC (linear in octaves, stops)", [(r[0], r[1]) for r in fc]), ("ANALOG (RC)", [(r[0], r[2]) for r in fc])], xr=(0, 1), yr=(-3.5, 0.2))
# 8. drift
dr = rows("voice_drift.csv")
svg("drift.svg", "One ANALOG VCO held 28 s: pitch of 0.5 s windows", "seconds", "cents re nominal",
    [(f"voice slot {s}", [(r[1], r[2]) for r in dr if r[0] == s]) for s in (0, 1)], xr=(0, 28), yr=(-3, 3))
# 9. waveforms
wf = rows("osc_waveforms_220.csv")
svg("waveforms.svg", "ANALOG VCO waveforms at 220 Hz (two periods, output-stage droop included)", "ms", "level",
    [(n, [(r[1], r[2]) for r in wf if r[0] == t]) for t, n in enumerate(["SAW", "SQR", "TRI", "SIN"])], xr=(0, 9.1), yr=(-1.4, 1.4))
print("plots in", OUT)
