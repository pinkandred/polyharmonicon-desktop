"""REVERB lab: spectrogram PNGs from the stereo float WAVs the lab writes into results/audio (numpy + zlib only).
   python3 spectro.py [wav ...]   → results/plots/<name>.png  (time →, log-ish frequency ↑, dB colour)"""
import sys, os, struct, zlib, glob
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, "results"); OUT = os.path.join(RES, "plots")

def read_wav(path):
    b = open(path, "rb").read(); o = 12; ch = 2; rate = 48000; data = None
    while o + 8 <= len(b):
        cid = b[o:o+4]; sz = struct.unpack("<I", b[o+4:o+8])[0]
        if cid == b"fmt ": ch = struct.unpack("<H", b[o+10:o+12])[0]; rate = struct.unpack("<I", b[o+12:o+16])[0]
        if cid == b"data": data = np.frombuffer(b[o+8:o+8+sz], dtype="<f4").reshape(-1, ch)
        o += 8 + sz + (sz & 1)
    return data, rate

def png(path, rgb):
    h, w, _ = rgb.shape
    raw = b"".join(b"\x00" + rgb[y].tobytes() for y in range(h))
    def chunk(t, d): c = struct.pack(">I", len(d)) + t + d; return c + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))

PAL = np.array([[0,0,16],[20,10,90],[110,20,130],[200,50,90],[250,140,30],[255,230,120],[255,255,230]], dtype=float)
def colour(v):                                    # v in 0…1
    x = np.clip(v, 0, 1) * (len(PAL) - 1); i = np.clip(x.astype(int), 0, len(PAL) - 2); f = (x - i)[..., None]
    return (PAL[i] * (1 - f) + PAL[i + 1] * f).astype(np.uint8)

def spectrogram(x, rate, nfft=2048, hop=256, fmax=12000, dyn=75):
    win = np.hanning(nfft); n = 1 + (len(x) - nfft) // hop
    S = np.empty((nfft // 2 + 1, n))
    for i in range(n):
        S[:, i] = np.abs(np.fft.rfft(x[i*hop:i*hop+nfft] * win))
    db = 20 * np.log10(S + 1e-12); db -= db.max()
    k = int(fmax / rate * nfft)
    return db[:k][::-1], k

def make(path, zoom=None):
    d, rate = read_wav(path); x = d[:, 0] if d.shape[1] else d
    if zoom: x = x[:int(zoom * rate)]
    db, k = spectrogram(x.astype(float), rate, nfft=512 if zoom else 2048, hop=16 if zoom else 256)
    img = colour((db + 75) / 75)
    os.makedirs(OUT, exist_ok=True)
    png(os.path.join(OUT, os.path.splitext(os.path.basename(path))[0] + ("_zoom" if zoom else "") + ".png"), img)

if __name__ == "__main__":
    args = sys.argv[1:]; zoom = None
    if args and args[0].startswith("--zoom="): zoom = float(args[0][7:]); args = args[1:]
    files = args or sorted(glob.glob(os.path.join(RES, "audio", "*.wav")))
    for f in files: make(f, zoom); print("spectrogram", os.path.basename(f), "zoom" if zoom else "")
