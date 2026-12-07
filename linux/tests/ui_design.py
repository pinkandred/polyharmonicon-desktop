#!/usr/bin/env python3
"""Interaction regressions for the approved physical workspaces."""
from ui_desktop import run, click, drag, check, visible, FAILS

# The mixer is an uncluttered console, with direct channel controls.
st = run(['ui=MIX', 'wait=300'] + drag('fader2', .5, .6, .5, .1))
check('MIX channel strip fader edits its track', st['desk']['tracks'][2]['vol'] > 80 and not st['_errs'], st['_errs'])
check('MIX has no rejected FX mini-button bank', not any(k.startswith('mixFx-') for k in st['_items']))

# PTRN keeps the 64-entry sequence in one horizontal electronic timeline.
chain = [f'deskChain["append",{i % 16}]' for i in range(64)]
st = run(chain + ['ui=PTRN', 'wait=300'] + click('chainEntry0'))
check('PTRN chain display preserves all 64 entries and selects its first pattern',
      len(st['desk']['ptrn']['chain']) == 64 and st['desk']['activePattern'] == 0 and visible(st, 'chainViewport') and not st['_errs'], st['_errs'])

st = run(['ui=FX', 'deskFxType[5,"delay"]', 'deskFxMode[5,5]', 'wait=300'] + click('fxDetail5') + drag('pk-SLOT 6 B-2', .5, .3, .5, 0), size='1280x720')
check('FX sixth processor detail edits its real bank B',
      st['desk']['fx']['slots'][5]['values'][6] != 20 and not st['_errs'], st['_errs'])
check('FX six processors visible in compact layout', all(visible(st, 'fxModule' + str(i)) for i in range(6)))

for mode in ('PLAY', 'SEQ', 'MOD', 'ENGINE', 'FX', 'MIX', 'SCALE', 'PTRN'):
    st = run(click('mode-' + mode), size='1000x620')
    check(f'Compact mode switch: {mode}', st['_ui'] == mode and not st['_errs'], st['_errs'])

print('ALL OK' if not FAILS else 'FAILED: ' + ', '.join(FAILS))
raise SystemExit(bool(FAILS))
