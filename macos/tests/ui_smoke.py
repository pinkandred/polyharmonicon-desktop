#!/usr/bin/env python3
"""Focused smoke of the real Qt desktop, using its existing verification interface."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
app = root / 'macos/build/PolyharmoniconDesktop.app/Contents/MacOS/PolyharmoniconDesktop'
out = root / 'macos/build/verification'
out.mkdir(parents=True, exist_ok=True)

def click(item):
    return [f'press=@{item}:0.5,0.5', f'release=@{item}:0.5,0.5', 'wait=180']

def dump(name):
    return [f'dump={out / (name + ".json")}', f'shot={out / (name + ".png")}']

steps = ['wait=300'] + dump('launch')
for mode in ['SEQ', 'ENGINE', 'SOUND', 'FX', 'MIX', 'SCALE', 'PTRN', 'PLAY']:
    steps += click('mode-' + mode) + ['wait=200'] + dump(mode.lower())
steps += click('trackPage') + click('trk7') + dump('track16')
steps += ['deskTrack[0]', 'deskSeqLen[64]', 'ui=SEQ', 'wait=250']
for size in [16, 32, 64]:
    steps += click('view' + str(size)) + dump('view' + str(size))
steps += ['deskSeqLen[16]', 'wait=250'] + click('view16')
steps += ['press=@rollBed:0.15625,0.56818', 'release=@rollBed:0.15625,0.56818', 'wait=200'] + dump('edited')
steps += click('playKey') + ['wait=800'] + dump('playing') + click('stopKey') + dump('stopped')
steps += ['ui=ENGINE', 'deskEngineSlot[1,41.667]', 'wait=250', 'smp["capKind",0]', 'smp["capArm"]', 'wait=200'] + dump('capture_unavailable')
steps += ['quit']
with tempfile.TemporaryDirectory(prefix='ph-macos-ui-') as data:
    env = dict(os.environ, XDG_DATA_HOME=data, POLYHARMONICON_SCRIPT=';'.join(steps))
    result = subprocess.run([str(app)], env=env, capture_output=True, text=True, timeout=60)
    (out / 'ui-smoke.log').write_text(result.stdout + result.stderr)
    assert result.returncode == 0, result.stderr
    errors = [line for line in result.stderr.splitlines() if any(word in line for word in
              ['TypeError', 'ReferenceError', 'failed to load', 'Cannot open', 'not installed',
               'no visible item', 'Could not load desktop font', 'implemented in both'])]
    assert not errors, '\n'.join(errors)
    states = {p.stem: json.loads(p.read_text()) for p in out.glob('*.json')}
    for mode in ['SEQ', 'ENGINE', 'SOUND', 'FX', 'MIX', 'SCALE', 'PTRN', 'PLAY']:
        assert states[mode.lower()]['_ui'] == mode
    first = states['launch']
    assert len(first['desk']['tracks']) == 16
    for item in ['strumSlot', 'sr1Deck', 'sr1ReelL', 'sr1ReelR', 'playKey']:
        assert first['_items'][item][4], item
    assert states['track16']['track'] == 15
    assert states['edited']['desk']['seq']['notes'], 'mouse did not create a sequencer note'
    assert states['playing']['playing'] and not states['stopped']['playing']
    workflow = states['capture_unavailable']['desk']['engineMain']['smpl']['workflow']
    assert not workflow['armed'] and 'UNAVAILABLE' in workflow['message'].upper()
    print('PASS Qt desktop: eight workspaces, assets/fonts, 16 tracks, 16/32/64 views, sequencer edit, transport, explicit capture gap')
