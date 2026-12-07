#!/usr/bin/env python3
"""Exercise the shipped Swift/DSP bridge through actual Core Audio callbacks."""
import ctypes as c
import json
import math
import os
from pathlib import Path
import struct
import tempfile
import time

root = Path(__file__).resolve().parents[2]
lib = root / 'macos/build/PolyharmoniconDesktop.app/Contents/Frameworks/libpolyharmonicon_bridge.dylib'
with tempfile.TemporaryDirectory(prefix='ph-macos-audio-') as data:
    os.environ['XDG_DATA_HOME'] = data
    os.environ.pop('PH_OFFLINE', None)
    ph = c.CDLL(str(lib))
    ph.ph_call.argtypes = [c.c_char_p, c.c_char_p]
    ph.ph_call.restype = ph.ph_state.restype = ph.ph_audio_error.restype = c.c_void_p
    ph.ph_free.argtypes = [c.c_void_p]
    def call(action, args=[]):
        p = ph.ph_call(action.encode(), json.dumps(args).encode())
        ph.ph_free(p)
    def state():
        p = ph.ph_state()
        try: return json.loads(c.string_at(p))
        finally: ph.ph_free(p)
    def pump(seconds):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            ph.ph_pump()
            time.sleep(.004)
    assert ph.ph_init() == 0
    pump(.2)
    assert ph.ph_audio_streaming() == 1
    assert not ph.ph_audio_error()
    call('master', [.12])
    call('padDown', [['mel', 1, 3]])
    call('deskTape', [True])
    call('deskTapeTransport', ['rec'])
    pump(.8)
    call('deskTapeTransport', ['stop'])
    pump(.15)
    wavs = list(Path(data).glob('polyharmonicon/tape/*.wav'))
    assert wavs, 'SR-1 did not write a recording'
    wav = wavs[0].read_bytes()
    assert wav[:4] == b'RIFF'
    offset = 12
    while offset + 8 <= len(wav):
        tag, size = struct.unpack_from('<4sI', wav, offset)
        if tag == b'data':
            samples = struct.unpack_from('<' + 'f' * (size // 4), wav, offset + 8)
            break
        offset += 8 + size + (size & 1)
    else: raise AssertionError('No WAV data chunk')
    assert len(samples) > 48000 and all(map(math.isfinite, samples))
    rms = math.sqrt(sum(v*v for v in samples) / len(samples))
    assert rms > .00001, 'live DSP recording is silent'
    before = state()['samples']
    call('smp', ['capKind', 3]); call('smp', ['capArm']); pump(.1)
    call('smp', ['capRec']); pump(.4); call('smp', ['capRec']); pump(.4)
    assert state()['samples'] > before, 'internal resampling did not add a sample'
    call('smp', ['capDisarm']); call('padUp', [['mel', 1, 3]])
    ph.ph_shutdown()
    print(f'PASS live Core Audio/DSP: streaming, finite non-silent SR-1 WAV ({len(samples)//2} frames, RMS {rms:.6f}), internal resampling')
