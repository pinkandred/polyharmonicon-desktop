#!/usr/bin/env python3
"""Focused real macOS app gestures and the existing STRUM/HOLD bridge decisions."""
import ctypes as c
import json
import math
import os
from pathlib import Path
import subprocess
import struct
import tempfile

root = Path(__file__).resolve().parents[2]
app = root / 'macos/build/PolyharmoniconDesktop.app/Contents/MacOS/PolyharmoniconDesktop'
out = root / 'macos/build/verification/smoked-glass'
out.mkdir(parents=True, exist_ok=True)

def capture(name):
    return [f'shot={out / (name + ".png")}', f'dump={out / (name + ".json")}']

steps = ['wait=3500', 'deskTrack[0]', 'deskEngineSlot[0,37.5]', 'wait=900'] + capture('dormant')
steps += ['wait=250'] + capture('dormant_later')
steps += ['deskTapeTransport["rec"]', 'wait=80']
steps += ['press=@strumSlot:0.5,0.52', 'wait=48'] + capture('initial')
steps += ['wait=220'] + capture('contact')
steps += ['wait=800'] + capture('stationary')
for i in range(10):
    steps += [f'move=@strumSlot:0.5,{0.52 - i * 0.006}', 'wait=90']
steps += capture('slow')
steps += ['move=@strumSlot:0.5,0.424', 'wait=16'] + capture('note_rise')
steps += ['wait=42'] + capture('note_bloom')
for i in range(8):
    steps += [f'move=@strumSlot:0.5,{0.46 - i * 0.045}', 'wait=12']
steps += capture('fast')
for i in range(8):
    steps += [f'move=@strumSlot:0.5,{0.15 + i * 0.1}', 'wait=12']
steps += capture('reversal')
steps += ['wait=180'] + capture('caught_up')
steps += ['release=@strumSlot:0.35,0.85', 'wait=64'] + capture('dissipate')
steps += ['press=@strumSlot:0.5,0.22', 'wait=32'] + capture('retouch')
steps += ['release=@strumSlot:0.5,0.22', 'wait=1100'] + capture('released')
steps += ['deskTapeTransport["stop"]', 'wait=100']
for i in range(12):
    y = 0.15 if i % 2 else 0.85
    steps += [f'press=@strumSlot:0.5,{y}', 'wait=20']
    if i == 10: steps += capture('repeated')
    steps += [f'release=@strumSlot:0.5,{y}', 'wait=24']
steps += ['wait=1100'] + capture('rapid_released')
steps += ['deskStripMode[1]', 'wait=250', 'press=@strumSlot:0.5,0.3', 'wait=100',
          'move=@strumSlot:0.5,0.65', 'wait=100', 'release=@strumSlot:0.5,0.65', 'wait=1100']
steps += capture('hold_released') + ['quit']
with tempfile.TemporaryDirectory(prefix='ph-strum-ui-') as data:
    env = dict(os.environ, XDG_DATA_HOME=data, POLYHARMONICON_SCRIPT=';'.join(steps))
    result = subprocess.run([str(app)], env=env, capture_output=True, text=True, timeout=40)
    (out / 'ui.log').write_text(result.stdout + result.stderr)
    assert result.returncode == 0, result.stderr
    assert not result.stderr.strip(), result.stderr
    states = {name: json.loads((out / (name + '.json')).read_text())
              for name in ['dormant', 'released', 'rapid_released', 'hold_released']}
    assert states['dormant']['strip']['mode'] == 'STRUM'
    assert 'strumOpticalCells' in states['dormant']['_items']
    assert 'strumPlasma' not in states['dormant']['_items']
    assert states['hold_released']['strip']['mode'] == 'HOLD'
    baseline_path = root / 'macos/build/verification/strum/baseline.json'
    baseline = json.loads(baseline_path.read_text()) if baseline_path.exists() else None
    for state in states.values():
        assert state['_items']['strumSlot'] == states['dormant']['_items']['strumSlot']
    if baseline:
        assert states['dormant']['_items']['strumSlot'] == baseline['_items']['strumSlot'], 'geometry changed'
    # Actual Core Audio callbacks recorded while the optical cells and pointer gestures ran.
    wavs = list(Path(data).glob('polyharmonicon/tape/*.wav'))
    assert wavs, 'No live strum recording'
    wav = wavs[0].read_bytes()
    offset = 12
    while offset + 8 <= len(wav):
        tag, size = struct.unpack_from('<4sI', wav, offset)
        if tag == b'data':
            samples = struct.unpack_from('<' + 'f' * (size // 4), wav, offset + 8)
            break
        offset += 8 + size + (size & 1)
    else: raise AssertionError('No WAV audio data')
    assert samples and all(map(math.isfinite, samples))
    rms = math.sqrt(sum(v * v for v in samples) / len(samples))
    assert rms > 0.00001, 'STRUM recording was silent'
    (out / 'strum-live.wav').write_bytes(wav)
    subprocess.run(['swift', str(root / 'macos/tests/strum_pixels.swift'), str(out)], check=True)
    print(f'PASS live STRUM audio with optical illumination: {len(samples) // 2} frames, finite samples, RMS {rms:.6f}')
    print('PASS actual macOS app: dormant, first/stationary contact, slow/fast travel, reversal, note bloom, repeated strums, release/retouch, HOLD; unchanged geometry; no QML warnings')

# Check the event observation independently of paint/frame timing. It must mirror the
# original single-degree decision, suppress repeats, and ignore non-harp modes/old tracks.
with tempfile.TemporaryDirectory(prefix='ph-strum-bridge-') as data:
    os.environ['XDG_DATA_HOME'] = data
    os.environ['PH_OFFLINE'] = '1'
    lib = app.parents[1] / 'Frameworks/libpolyharmonicon_bridge.dylib'
    ph = c.CDLL(str(lib))
    ph.ph_call.argtypes = [c.c_char_p, c.c_char_p]
    ph.ph_call.restype = c.c_void_p
    ph.ph_free.argtypes = [c.c_void_p]
    def call(name, args=()):
        p = ph.ph_call(name.encode(), json.dumps(args).encode())
        if not p: return None
        try: return json.loads(c.string_at(p))['v']
        finally: ph.ph_free(p)
    assert ph.ph_init() == 0
    call('deskTrack', [0]); call('deskEngineSlot', [0, 37.5])
    assert call('stripTouch', [0.5, True]) == {'strumDegree': 10}
    assert call('stripTouch', [0.501, False]) is None
    assert call('stripTouch', [0.1, False]) == {'strumDegree': 18}
    assert call('stripTouch', [0.8, False]) == {'strumDegree': 4}
    call('stripEnd')
    assert call('stripTouch', [0.8, True]) == {'strumDegree': 4}
    call('stripEnd'); call('deskStripMode', [1])
    assert call('stripTouch', [0.3, True]) == {'strumDegree': 14}
    call('deskTrack', [1])
    assert call('stripTouch', [0.6, False]) is None
    call('stripEnd')
    assert call('stripTouch', [0.5, True]) is None
    call('stripEnd'); ph.ph_shutdown()
    print('PASS bridge: STRUM/HOLD accepted-degree events, repeat suppression, reversal, same-zone retouch, track guard, no false MOD flares')
