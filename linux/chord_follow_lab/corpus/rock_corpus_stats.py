#!/usr/bin/env python3
"""Tonic-relative chord statistics from the Rock Corpus (de Clercq & Temperley), RS200 expanded analyses.

Usage: rock_corpus_stats.py <dir with *_dt.txt / *_tdc.txt expanded files> <out.json>

CORPUS: 200 Rolling Stone-500 songs (1950s-2000s), harmonic analyses typed by ear as Roman numerals by two annotators
(dt, tdc). Both annotators' files are loaded; the 'primary' stats use dt only so no song is counted twice, and 'tdc'
is reported separately as an annotator-agreement check.
BIASES (also in CHORD_FOLLOW_RESEARCH.md): canon-rock/soul skew, mostly guitar-band, US/UK, male, 1950s-90s; no
jazz, no electronic, no film/game/ambient music; Roman numerals discard voicing/inversion/register entirely; every
song is a tonic-relative analysis chosen by the annotator (a keyless drone song is forced into a key).
"""
import sys, re, json, glob, os, math
from collections import Counter, defaultdict

RN = {'I':0,'II':2,'III':4,'IV':5,'V':7,'VI':9,'VII':11}
tok_re = re.compile(r'^(b|#)?(VII|VI|IV|V|III|II|I|vii|vi|iv|v|iii|ii|i)(.*)$')

def rn_pc(s):
    m = re.match(r'^(b|#)?(VII|VI|IV|V|III|II|I|vii|vi|iv|v|iii|ii|i)$', s)
    if not m: return None
    pc = RN[m.group(2).upper()]
    if m.group(1) == 'b': pc -= 1
    if m.group(1) == '#': pc += 1
    return pc % 12

def parse_chord(t):
    """-> (rootpc rel tonic, triad class, seventh) or None."""
    m = tok_re.match(t)
    if not m: return None
    acc, num, rest = m.groups()
    base = rest.split('/')[0]
    applied = rest.split('/')[1] if '/' in rest else None
    pc = RN[num.upper()] + (-1 if acc == 'b' else 1 if acc == '#' else 0)
    upper = num.isupper()
    if applied:
        tgt = rn_pc(applied)
        if tgt is None: return None
        pc = (pc + tgt) % 12
    pc %= 12
    quality = 'maj' if upper else 'min'
    seventh = ''
    if 'o' in base or 'x' in base or 'h' in base: quality = 'dim'
    if 'a' in base and upper: quality = 'aug'
    if base.startswith('s') or 's4' in base or 's2' in base: quality = 'sus'
    if 'x7' in base: seventh = 'dim7'
    elif 'h7' in base or 'h65' in base or 'h43' in base or 'h42' in base: seventh = 'hdim7'
    elif 'd7' in base or 'd65' in base or 'd43' in base or 'd42' in base: seventh = 'dom7'
    elif re.search(r'(7|65|43|42)', base):
        seventh = 'dom7' if (num == 'V' and upper and not applied is None or (num=='V' and upper)) else ('maj7' if upper else 'min7')
        if applied: seventh = 'dom7'
    return (pc, quality, seventh, bool(applied))

def load(path):
    toks = open(path, errors='ignore').read().split()
    seqs, cur = [], []
    for t in toks:
        if t.startswith('['):
            if cur: seqs.append(cur); cur = []
            continue
        if t in ('|', '.', 'R') or t == '': continue
        c = parse_chord(t)
        if c: cur.append(c)
    if cur: seqs.append(cur)
    return seqs

def tonic_class(seqs):
    maj = sum(1 for s in seqs for c in s if c[0] == 0 and c[1] == 'maj')
    mnr = sum(1 for s in seqs for c in s if c[0] == 0 and c[1] == 'min')
    return 'minor' if mnr > maj else 'major'

def key(c): return f"{c[0]}:{c[1]}"

def changes(seq):
    out = []
    for c in seq:
        k = key(c)
        if not out or out[-1] != k: out.append(k)
    return out

def build(files):
    uni = {'major': Counter(), 'minor': Counter()}
    big = {'major': defaultdict(Counter), 'minor': defaultdict(Counter)}
    root_int = {'major': Counter(), 'minor': Counter()}
    repeats = 0; total_tok = 0; songs = {'major': 0, 'minor': 0}
    seq_by_song = []
    sevenths = Counter(); applied = 0; nchords = 0
    for f in files:
        seqs = load(f)
        if not seqs: continue
        tc = tonic_class(seqs); songs[tc] += 1
        for s in seqs:
            total_tok += len(s)
            for c in s:
                nchords += 1; sevenths[c[2] or 'triad'] += 1; applied += c[3]
            ch = changes(s)
            repeats += len(s) - len(ch)
            seq_by_song.append((tc, ch))
            for k in ch: uni[tc][k] += 1
            for a, b in zip(ch, ch[1:]):
                big[tc][a][b] += 1
                ra = int(a.split(':')[0]); rb = int(b.split(':')[0])
                root_int[tc][(rb - ra) % 12] += 1
    return dict(uni=uni, big=big, root_int=root_int, repeats=repeats, total=total_tok, songs=songs,
                seq_by_song=seq_by_song, sevenths=sevenths, applied=applied, nchords=nchords)

def history_gain(seq_by_song, folds=5):
    """Held-out (by song) cross-entropy of next-chord under unigram / bigram / trigram, add-k smoothed with backoff."""
    songs = [(tc, ch) for tc, ch in seq_by_song]
    # group per file would be better but seq_by_song is per key-segment: fold by index (segments of one song stay adjacent)
    res = {1: [0, 0], 2: [0, 0], 3: [0, 0]}
    V = 40.0
    for fold in range(folds):
        train = [s for i, s in enumerate(songs) if (i * 7919) % folds != fold]
        test = [s for i, s in enumerate(songs) if (i * 7919) % folds == fold]
        u = Counter(); b = defaultdict(Counter); t = defaultdict(Counter)
        for _, ch in train:
            for k in ch: u[k] += 1
            for x, y in zip(ch, ch[1:]): b[x][y] += 1
            for x, y, z in zip(ch, ch[1:], ch[2:]): t[(x, y)][z] += 1
        U = sum(u.values())
        def p1(z): return (u[z] + 0.5) / (U + 0.5 * V)
        def p2(y, z):
            c = b[y]; n = sum(c.values())
            return (c[z] + 2 * p1(z)) / (n + 2)
        def p3(x, y, z):
            c = t[(x, y)]; n = sum(c.values())
            return (c[z] + 2 * p2(y, z)) / (n + 2)
        for _, ch in test:
            for z in ch[2:]: pass
            for i in range(2, len(ch)):
                x, y, z = ch[i - 2], ch[i - 1], ch[i]
                for k, p in ((1, p1(z)), (2, p2(y, z)), (3, p3(x, y, z))):
                    res[k][0] += -math.log2(p); res[k][1] += 1
    return {k: v[0] / v[1] for k, v in res.items()}

def top(counter, n=15):
    tot = sum(counter.values())
    return [(k, c, round(100 * c / tot, 1)) for k, c in counter.most_common(n)]

if __name__ == '__main__':
    d, out = sys.argv[1], sys.argv[2]
    result = {}
    for ann in ('dt', 'tdc'):
        files = sorted(glob.glob(os.path.join(d, f'*_{ann}.txt')))
        r = build(files)
        result[ann] = r
        print(f"== annotator {ann}: {len(files)} files, songs major/minor tonic = {r['songs']}, chord tokens {r['total']}, "
              f"repeat-collapsed {r['repeats']}, applied chords {r['applied']}/{r['nchords']}")
        print("   sevenths:", dict(r['sevenths']))
        for tc in ('major', 'minor'):
            print(f"  [{tc}-tonic songs] distinct chord changes: {sum(r['uni'][tc].values())}")
            print("   top chords (rel root:triad):", top(r['uni'][tc], 14))
            print("   root-interval of changes (semis up):", [(k, round(100*c/sum(r['root_int'][tc].values()),1)) for k, c in sorted(r['root_int'][tc].items())])
    r = result['dt']
    print("== held-out next-chord cross-entropy bits (dt, all songs): ", history_gain(r['seq_by_song']))
    # export compact JSON used by the Swift lab
    exp = {}
    for ann in ('dt', 'tdc'):
        r = result[ann]
        exp[ann] = {tc: {'uni': dict(r['uni'][tc]), 'big': {a: dict(c) for a, c in r['big'][tc].items()},
                         'rootInterval': {str(k): v for k, v in r['root_int'][tc].items()}, 'songs': r['songs'][tc]}
                    for tc in ('major', 'minor')}
    json.dump(exp, open(out, 'w'), indent=0, sort_keys=True)
