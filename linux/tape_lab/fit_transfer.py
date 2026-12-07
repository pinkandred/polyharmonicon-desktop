"""SR-1 research tool: fit the tape transfer curve y = x / (1 + |x/s|^p)^(1/p) to datasheet third-harmonic data.

Targets (EMTEC/BASF Studio Master 911 data sheet, recommended bias, 1 kHz, 320 nWb/m reference; SM911 is a
456-class 'standard bias' studio tape):
    15 ips: THD3 0.10 % @ 0 dB, 0.25 % @ +4 dB, 1 % @ +9 dB (MOL1/3), 3 % @ +12.5 dB (MOL)
    30 ips: THD3 0.04 % @ 0 dB, 0.17 % @ +4 dB, 1 % @ +10 dB,         3 % @ +13.0 dB
x = 1.0 is the peak of the reference-level sine.
"""
import numpy as np

TARGETS = {
    15: [(0, 0.10), (4, 0.25), (9, 1.0), (12.5, 3.0)],
    30: [(0, 0.04), (4, 0.17), (10, 1.0), (13.0, 3.0)],
}
N = 2048
ph = 2 * np.pi * np.arange(N) / N
S1, S3, S5 = np.sin(ph), np.sin(3 * ph), np.sin(5 * ph)

def curve(x, s, p):
    return x / (1 + np.abs(x / s) ** p) ** (1 / p)

def harmonics(amp, s, p):
    y = curve(amp * S1, s, p)
    a1 = 2 / N * np.dot(y, S1); a3 = 2 / N * np.dot(y, S3); a5 = 2 / N * np.dot(y, S5)
    return a1, abs(a3 / a1), abs(a5 / a1)

def err(s, p, tg):
    e = 0
    for L, t in tg:
        _, h3, _ = harmonics(10 ** (L / 20), s, p)
        e += (20 * np.log10(max(h3, 1e-12) * 100) - 20 * np.log10(t)) ** 2
    return e

if __name__ == "__main__":
    for ips, tg in TARGETS.items():
        best = None
        for p in np.arange(1.6, 4.01, 0.02):
            for s in np.arange(2.0, 20.0, 0.05):
                e = err(s, p, tg)
                if best is None or e < best[0]: best = (e, s, p)
        e, s, p = best
        print(f"{ips} ips: s={s:.2f} p={p:.2f} rms err={np.sqrt(e/len(tg)):.2f} dB")
        print("   level  THD3%  target   HD5%   gain(dB, fundamental re linear)")
        for L in [-10, -6, 0, 4, 6, 9, 10, 12.5, 13, 16, 20]:
            a = 10 ** (L / 20); a1, h3, h5 = harmonics(a, s, p)
            t = dict(tg).get(L, None)
            print(f"   {L:5.1f}  {100*h3:6.3f}  {'' if t is None else f'{t:5.2f}':>6}  {100*h5:6.3f}  {20*np.log10(a1/a):6.2f}")
