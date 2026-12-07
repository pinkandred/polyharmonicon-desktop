"""SR-1 research tool: polyphase IIR half-band filter design (Laurent de Soras' HIIR method, elliptic-based) and a
check of the resulting 2x up/down response. Same algorithm as SR1Tape.swift's HalfbandDesign, so the numbers
printed here are the ones the real-time code uses."""
import numpy as np, math, sys

def transition_param(tbw):
    k = math.tan((1 - tbw * 2) * math.pi / 4); k *= k
    kksqrt = (1 - k * k) ** 0.25
    e = 0.5 * (1 - kksqrt) / (1 + kksqrt)
    e2 = e * e; e4 = e2 * e2
    q = e * (1 + e4 * (2 + e4 * (15 + 150 * e4)))
    return k, q

def acc_num(q, order, c):
    i, j, acc = 0, 1, 0.0
    while True:
        v = q ** (i * (i + 1)) * math.sin((i * 2 + 1) * c * math.pi / order) * j
        acc += v; j = -j; i += 1
        if abs(v) <= 1e-100: return acc

def acc_den(q, order, c):
    i, j, acc = 1, -1, 0.0
    while True:
        v = q ** (i * i) * math.cos(i * 2 * c * math.pi / order) * j
        acc += v; j = -j; i += 1
        if abs(v) <= 1e-100: return acc

def coefs(n, tbw):
    k, q = transition_param(tbw); order = n * 2 + 1; out = []
    for idx in range(n):
        c = idx + 1
        num = acc_num(q, order, c) * q ** 0.25
        den = acc_den(q, order, c) + 0.5
        ww = num / den; wwsq = ww * ww
        x = math.sqrt((1 - wwsq * k) * (1 - wwsq / k)) / (1 + wwsq)
        out.append((1 - x) / (1 + x))
    return out

def response(cf, f):
    """Half-band lowpass H(z) = 0.5 * (A0(z^2) + z^-1 A1(z^2)) at the high rate; f in cycles/sample (high rate)."""
    z = np.exp(1j * 2 * np.pi * f); z2 = z * z
    a0 = np.ones_like(z); a1 = np.ones_like(z)
    for i, c in enumerate(cf):
        ap = (c + 1 / z2) / (1 + c / z2)
        if i % 2 == 0: a0 = a0 * ap
        else: a1 = a1 * ap
    return 0.5 * (a0 + a1 / z)

if __name__ == "__main__":
    for n, tbw in [(8, 0.04), (10, 0.04), (12, 0.04), (12, 0.035)]:
        cf = coefs(n, tbw)
        f = np.linspace(0, 0.5, 20001)
        H = np.abs(response(cf, f))
        pb = f <= 0.25 - tbw; sb = f >= 0.25 + tbw
        # group delay at low frequency (samples at the high rate)
        ph = np.unwrap(np.angle(response(cf, np.array([0.001, 0.002]))))
        gd = -(ph[1] - ph[0]) / (2 * np.pi * 0.001)
        print(f"n={n} tbw={tbw}: passband ripple {20*np.log10(H[pb].max()):.2e}..{20*np.log10(H[pb].min()):.2e} dB, stopband {20*np.log10(H[sb].max()):.1f} dB, LF group delay {gd:.2f} hi-rate samples")
        if len(sys.argv) > 1: print("   coefs:", ", ".join(f"{c:.12f}" for c in cf))
