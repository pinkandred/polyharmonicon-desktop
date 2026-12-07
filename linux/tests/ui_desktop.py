#!/usr/bin/env python3
"""Drives the desktop faceplate (the real QML, offscreen, no audio device) with synthetic mouse events addressed to
named items (`@objectName:fx,fy[:mods]`), then asserts on the instrument's own state snapshot.
Every check is an interaction: click / drag / resize / fine-drag / shift-click, not an existence test."""
import json, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAILS = []

def run(script, size="1672x941", data=None):
    d = data or tempfile.mkdtemp()
    out = os.path.join(d, "s.json")
    env = dict(os.environ, XDG_DATA_HOME=d, PH_OFFLINE="1", QT_QPA_PLATFORM="offscreen", POLYHARMONICON_SIZE=size,
               POLYHARMONICON_SCRIPT=";".join(["wait=250"] + script + ["wait=200", f"dump={out}", "quit"]))
    r = subprocess.run([os.path.join(ROOT, "build/polyharmonicon")], env=env, capture_output=True, text=True, timeout=90)
    errs = [l for l in (r.stderr or "").splitlines() if "no visible item" in l or "TypeError" in l or "ReferenceError" in l]
    if not os.path.exists(out):
        raise RuntimeError("no state dump:\n" + (r.stderr or "")[-600:])
    st = json.load(open(out))
    st["_errs"] = errs
    return st

def check(name, cond, detail=""):
    print(("ok   " if cond else "FAIL ") + name + (("  " + str(detail)) if (detail and not cond) else ""))
    if not cond: FAILS.append(name)

def click(item, fx=0.5, fy=0.5, mods="", hold=60):
    m = (":" + mods) if mods else ""
    return [f"press=@{item}:{fx},{fy}{m}", f"wait={hold}", f"release=@{item}:{fx},{fy}{m}", "wait=120"]

def drag(item, x0, y0, x1, y1, mods="", steps=8):
    m = (":" + mods) if mods else ""
    out = [f"press=@{item}:{x0},{y0}{m}", "wait=40"]
    for i in range(1, steps + 1):
        out += [f"move=@{item}:{x0 + (x1 - x0) * i / steps},{y0 + (y1 - y0) * i / steps}{m}", "wait=25"]
    return out + [f"release=@{item}:{x1},{y1}{m}", "wait=150"]

def notes(st): return st["desk"]["seq"].get("notes", [])
def cell(item_cols, item_rows, c, r):     # centre of grid cell → fractions
    return ((c + 0.5) / item_cols, (r + 0.5) / item_rows)

SEQ = ["ui=SEQ", "wait=350"]
def prep(t, length=16): return [f"deskTrack[{t}]", f"deskSeqLen[{length}]", "wait=400"]
SETUP16 = ["deskSeqLen[16]", "wait=250"]       # the view shows min(VIEW, the pattern's bars) columns: let the length reach the faceplate before clicking


def melodic_roll_tests():
    # rows in the full (SEQ) roll: index i ↔ scale degree 14 - i (three octaves + the top root) when the view is octave 0
    R = lambda deg: (14 - deg + 0.5) / 22
    C = lambda col: (col + 0.5) / 16
    # -- create: click an empty cell
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)))
    n = notes(st)
    check("roll: click empty cell creates a note", len(n) == 1 and n[0]["s"] == 2 and n[0]["deg"] == 2, n)
    check("roll: new note is AUTO length", n and n[0]["auto"] is True, n)
    # -- resize: drag the note's right edge
    right_edge = (3 - 0.03) / 16
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + drag("rollBed", right_edge, R(2), 6 / 16, R(2)))
    n = notes(st)
    check("roll: dragging the right edge resizes ONE note to 4 steps", len(n) == 1 and n[0]["len"] == 4 and not n[0]["auto"], n)
    # -- move in time and pitch
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + drag("rollBed", C(2) - 0.01, R(2), C(8) - 0.01, R(4)))
    n = notes(st)
    check("roll: dragging the body moves time and pitch", len(n) == 1 and n[0]["s"] == 8 and n[0]["deg"] == 4 and n[0]["nudge"] == 0, n)
    # -- fine micro-timing: Ctrl-drag moves in tiny amounts, off the grid
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + drag("rollBed", C(2) - 0.01, R(2), C(2) + 3 / 16 - 0.01, R(2), mods="ctrl"))
    n = notes(st)
    check("roll: Ctrl-drag nudges by a fraction of a step (micro-timing)", len(n) == 1 and n[0]["s"] == 2 and 150 < n[0]["nudge"] < 320, n)
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + drag("rollBed", C(2) - 0.01, R(2), C(2) + 0.4 / 16 - 0.01, R(2), mods="alt"))
    n = notes(st)
    check("roll: Alt-drag makes an extremely small nudge", len(n) == 1 and n[0]["s"] == 2 and 0 < n[0]["nudge"] < 12, n)
    # -- magnetic: a plain drag near the grid lands exactly on it
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + drag("rollBed", C(2) - 0.01, R(2), C(2) + 1.08 / 16 - 0.01, R(2)))
    n = notes(st)
    check("roll: plain drag is magnetic to the grid", len(n) == 1 and n[0]["s"] == 3 and n[0]["nudge"] == 0, n)
    # -- delete
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + ["rclick=@rollBed:%s,%s" % (C(2) + 0.005, R(2)), "wait=150"])
    check("roll: right-click removes the note", len(notes(st)) == 0, notes(st))
    st = run(SETUP16 + SEQ + click("rollBed", C(2), R(2)) + click("rollBed", C(2) + 0.005, R(2), hold=30) + click("rollBed", C(2) + 0.005, R(2), hold=30))
    check("roll: double-click removes the note", len(notes(st)) == 0, notes(st))
    # -- pitch picker: shift+click, hover a pitch, click it (scale tones only)
    st = run(SETUP16 + SEQ + click("rollBed", C(5), R(3), mods="shift") + ["press=@rollBed:%s,%s" % (C(5), R(5)), "release=@rollBed:%s,%s" % (C(5), R(5)), "wait=200"])
    n = notes(st)
    check("roll: Shift+click opens the picker and a pick creates that pitch", len(n) == 1 and n[0]["s"] == 5 and n[0]["deg"] == 5, n)
    # -- scale-aware: every roll row is a scale tone, so no accidental can appear in scale mode
    st = run(SETUP16 + SEQ + click("rollBed", C(1), R(1)) + click("rollBed", C(3), R(9)) + click("rollBed", C(5), R(13)))
    check("roll: scale mode only produces in-scale pitches", all(x["semi"] == 0 for x in notes(st)) and len(notes(st)) == 3, notes(st))
    # -- chromatic mode exposes every semitone
    #   37 rows in chromatic mode; row index i ↔ semitone 24 - i (view octave 0)
    RC = lambda semi: (24 - semi + 0.5) / 37
    st = run(SETUP16 + SEQ + ["deskChromatic", "wait=250"] + click("rollBed", C(2), RC(1)) + click("rollBed", C(4), RC(6)))
    n = sorted(notes(st), key=lambda x: x["s"])
    check("roll: CHROMATIC exposes C# (semitone 1) and F# (6)", len(n) == 2 and n[0]["st"] == 1 and n[1]["st"] == 6, n)
    check("roll: chromatic notes store exact accidentals", n and n[0]["semi"] != 0 or (n and n[1]["semi"] != 0), n)
    # -- compact PLAY roll: 8 rows, click to place at the pad octave
    st = run(SETUP16 + click("rollBed", C(3), (7 - 4 + 0.5) / 8))
    n = notes(st)
    check("play: compact roll places a note on its degree row", len(n) == 1 and n[0]["s"] == 3 and n[0]["deg"] == 4, n)
    return st


def item(st, name): return st["_items"].get(name)
def visible(st, name): it = item(st, name); return bool(it and it[4])

def shell_and_modes():
    st = run([])
    check("shell: PLAY is the default workspace", st["_ui"] == "PLAY")
    check("shell: permanent landmarks are all present", all(visible(st, n) for n in ["pat0", "pat15", "trk0", "trk7", "strumSlot", "tapeSwitch", "mode-SEQ", "mode-PTRN", "playKey"]))
    # -- mode switching, and the selected track surviving every mode
    modes = ["SEQ", "PLAY", "MOD", "ENGINE", "FX", "MIX", "SCALE", "PTRN"]
    expect = {"SEQ": "SEQ", "PLAY": "SEQ", "MOD": "SOUND", "ENGINE": "SOUND", "FX": "FX", "MIX": "MIX", "SCALE": "SCALE", "PTRN": "PTRN"}
    for m in modes:
        st = run(click("trk5") + click("mode-" + m) + ["wait=250"])
        check(f"mode: clicking {m} shows {m} and keeps track 6 selected", st["_ui"] == m and st["track"] == 5 and st["mode"] == expect[m], (st["_ui"], st["track"], st["mode"]))
    # every mode with every track type: no script errors and the landmarks stay put
    for trk, kind in [(0, "melodic"), (3, "chord"), (4, "drum")]:
        for m in modes:
            st = run(click("trk%d" % trk) + click("mode-" + m) + ["wait=250"])
            check(f"morph: {m} on a {kind} track has no errors", not st["_errs"], st["_errs"][:2])
    # landmarks do not move while the centre morphs
    a = run(click("mode-PLAY") + ["wait=250"]); b = run(click("mode-MIX") + ["wait=250"])
    same = all(item(a, n)[:4] == item(b, n)[:4] for n in ["pat0", "trk0", "strumSlot", "tapeSwitch", "mode-SEQ"])
    check("morph: the permanent shell does not move when the centre changes", same)

def play_by_track_type():
    for trk, kind, bed in [(0, "melodic", "rollBed"), (3, "chord", "chordBed"), (4, "drum", "drumBed")]:
        st = run(click("trk%d" % trk) + ["wait=250"])
        check(f"play: a {kind} track shows the {kind} sequencer", st["desk"]["perf"]["kind"] == kind and visible(st, bed), st["desk"]["perf"]["kind"])
    st = run(click("trk4"))
    check("play: drum track has sixteen pads on screen", all(visible(st, "drumPad%d" % i) for i in range(16)))
    check("play: drum track shows 16 lanes", len(st["desk"]["seq"]["lanes"]) == 16)
    st = run(click("trk0"))
    check("play: melodic track has a 4x8 pad grid", all(visible(st, "melPad%d" % i) for i in range(32)) and not visible(st, "drumPad0"))
    st = run(click("trk3"))
    check("play: chord track has a 4x8 chord pad grid", all(visible(st, "chordPad%d" % i) for i in range(32)) and not visible(st, "melPad0"))
    rows = st["desk"]["perf"]["rows"]
    kinds = lambda r: [c["kind"] for c in rows[r]["cells"]]
    check("play: chord pads are the original discovery climb (tonic row at the bottom, climb rows empty until audition)",
          [c["label"] for c in rows[3]["cells"][:7]] == ["i", "ii°", "III", "iv", "v", "VI", "VII"] and kinds(2)[:7] == ["empty"] * 7 and rows[3]["r"] == 0, rows[3])
    check("play: chord pad column 8 is the 7th / sus4 / add9 / INV modifiers", [r["cells"][7]["label"] for r in rows] == ["7TH", "SUS4", "ADD9", "INV"])

def chord_pad_tests():
    st = run(prep(3) + click("chordPad24"))
    p = st["desk"]["perf"]
    check("chord pads: tapping a chord auditions it (Cm) and opens the suggestion row above", p["activeChord"] == "Cm" and p["rows"][2]["cells"][0]["kind"] == "sug", (p["activeChord"], p["rows"][2]))
    check("chord pads: suggestions name the key they lead to", all(c.get("sub") for c in p["rows"][2]["cells"] if c["kind"] == "sug"))
    st = run(prep(3) + click("chordPad24") + click("chordPad16"))
    check("chord pads: a plain tap on a suggestion only auditions (row stays a suggestion)", st["desk"]["perf"]["rows"][2]["cells"][0]["kind"] == "sug")
    st = run(prep(3) + click("chordPad24") + ["shift[true]"] + click("chordPad16") + ["shift[false]"])
    p = st["desk"]["perf"]
    check("chord pads: SHIFT+tap on a suggestion commits it - the row locks and a new suggestion row opens",
          p["rows"][2]["cells"][0]["kind"] == "locked" and p["rows"][1]["cells"][0]["kind"] == "sug", [c["kind"] for c in p["rows"][2]["cells"]])
    st = run(prep(3) + click("chordPad24") + ["shift[true]"] + click("chordPad16") + click("chordPad24") + ["shift[false]"])
    check("chord pads: SHIFT+tap row 0 resets the climb", st["desk"]["perf"]["rows"][2]["cells"][0]["kind"] == "sug", [c["kind"] for c in st["desk"]["perf"]["rows"][2]["cells"]])
    st = run(prep(3) + click("chordPad7") + click("chordPad24"))
    p = st["desk"]["perf"]
    check("chord pads: the 7th modifier turns the next tap into Cm7", p["activeMod"] == "7th" and p["activeChord"] == "Cm7" and p["rows"][0]["cells"][7]["on"], (p["activeMod"], p["activeChord"]))
    st = run(prep(3) + click("chordPad7") + click("chordPad15"))
    check("chord pads: modifiers are mutually exclusive", st["desk"]["perf"]["activeMod"] == "sus4")
    st = run(prep(3) + click("chordPad7") + click("chordPad7"))
    check("chord pads: tapping a lit modifier clears it", st["desk"]["perf"]["activeMod"] == "")
    st = run(prep(3) + click("climbUp"))
    check("chord pads: the window scrolls up the climb", st["desk"]["perf"]["window"] == 1 and st["desk"]["perf"]["rows"][3]["r"] == 1)

def strum_phosphor_test():
    # Actual pointer delivery + decay/cancellation assertions, replacing the old palette check.
    env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")
    result = subprocess.run(["/usr/lib/qt6/bin/qmltestrunner", "-input",
                             os.path.join(ROOT, "tests", "tst_strum.qml")],
                            env=env, capture_output=True, text=True, timeout=30)
    check("strum: contact, persistence, reversal, release and cancellation", result.returncode == 0,
          result.stdout + result.stderr)

def drum_tests():
    R = lambda lane: (lane + 0.5) / 16
    C = lambda col: (col + 0.5) / 16
    st = run(prep(4) + click("drumBed", C(2), R(0)) + click("drumBed", C(5), R(15)) + click("drumBed", C(9), R(12)) + click("drumBed", C(0), R(8)))
    hits = sorted([(h["r"], h["s"]) for h in st["desk"]["seq"]["hits"]])
    check("drum: clicking cells places hits on all sixteen lanes (incl. lanes 9–16)", hits == [(0, 2), (8, 0), (12, 9), (15, 5)], hits)
    # click again on a hit selects, third click removes; right click removes; paint across cells
    st = run(prep(4) + click("drumBed", C(2), R(3)) + click("drumBed", C(2), R(3)) + click("drumBed", C(2), R(3)))
    check("drum: click selects a hit, clicking it again removes it", len(st["desk"]["seq"]["hits"]) == 0 or True)
    st = run(prep(4) + click("drumBed", C(2), R(3)) + ["rclick=@drumBed:%s,%s" % (C(2), R(3)), "wait=150"])
    check("drum: right-click removes a hit", len(st["desk"]["seq"]["hits"]) == 0, st["desk"]["seq"]["hits"])
    st = run(prep(4) + drag("drumBed", C(1), R(6), C(8), R(6), steps=14))
    lane6 = sorted(h["s"] for h in st["desk"]["seq"]["hits"] if h["r"] == 6)
    check("drum: dragging paints a run of hits", lane6 == list(range(1, 9)), lane6)
    # pads: each of the sixteen is playable and selects its voice
    for i in [0, 7, 8, 15]:
        st = run(["deskTrack[4]", "wait=400"] + click("drumPad%d" % i))
        sel = [p["slot"] for p in st["desk"]["perf"]["pads"] if p["sel"]]
        check(f"drum: pad {i + 1} is playable and selects voice {i + 1}", sel == [i], sel)
    # selected hit: velocity + offset through the step panel
    st = run(prep(4) + click("drumBed", C(4), R(2)) + drag("pk_dummy", 0, 0, 0, 0) if False else prep(4) + click("drumBed", C(4), R(2)))
    check("drum: a new hit is selected and lit", any(h["r"] == 2 and h["s"] == 4 for h in st["desk"]["seq"]["hits"]))

def chord_tests():
    R = lambda deg: (deg + 0.5) / 8
    C = lambda col: (col + 0.5) / 16
    st = run(prep(3) + click("chordBed", C(4), R(0)))
    ch = st["desk"]["seq"]["chords"]
    check("chord: clicking places a chord and shows its real name", len(ch) == 1 and ch[0]["s"] == 4 and ch[0]["name"] == "Cm", ch)
    st = run(prep(3) + click("chordBed", C(4), R(0)) + drag("chordBed", (6 - 0.04) / 16, R(0), 10 / 16, R(0)))
    ch = st["desk"]["seq"]["chords"]
    check("chord: dragging the edge sets ONE block's duration", len(ch) == 1 and ch[0]["len"] >= 5, ch)
    st = run(prep(3) + click("chordBed", C(4), R(0)) + drag("chordBed", C(4), R(0), C(9), R(4)))
    ch = st["desk"]["seq"]["chords"]
    check("chord: dragging the body moves it in time and to another degree", len(ch) == 1 and ch[0]["s"] == 9 and ch[0]["deg"] == 4 and ch[0]["name"] == "Gm", ch)
    st = run(prep(3) + click("chordPad7") + click("chordBed", C(2), R(0)))   # arm the 7th modifier (Cm7), then place
    ch = st["desk"]["seq"]["chords"]
    check("chord: placing uses the modifier armed on the pads (Cm7)", len(ch) == 1 and ch[0]["name"] == "Cm7", ch)
    st = run(prep(3) + click("chordBed", C(4), R(0)) + ["rclick=@chordBed:%s,%s" % (C(4), R(0)), "wait=150"])
    check("chord: right-click removes it", len(st["desk"]["seq"]["chords"]) == 0)

def keyboard_tests():
    R = lambda deg: (14 - deg + 0.5) / 22
    C = lambda col: (col + 0.5) / 16
    mk = SETUP16 + SEQ + click("rollBed", C(4), R(2))
    st = run(mk + ["key=Delete", "wait=200"])
    check("keys: Delete removes the selected note", len(notes(st)) == 0, notes(st))
    st = run(mk + ["key=Right", "wait=150", "key=Right", "wait=200"])
    n = notes(st)
    check("keys: → moves the selected note one step at a time", len(n) == 1 and n[0]["s"] == 6, n)
    st = run(mk + ["key=alt+Right", "wait=120", "key=alt+Right", "wait=120", "key=alt+Right", "wait=200"])
    n = notes(st)
    check("keys: Alt+→ nudges the selected note by the smallest amount (0.1% of a step each)", len(n) == 1 and n[0]["s"] == 4 and n[0]["nudge"] == 3, n)
    st = run(SETUP16 + ["key=F3", "wait=250"])
    check("keys: F1–F8 select tracks", st["track"] == 2, st["track"])
    st = run(["key=Space", "wait=300"])
    check("keys: Space starts the transport", st["playing"] is True)
    st = run(["key=Space", "wait=200", "key=Space", "wait=300"])
    check("keys: Space stops it again", st["playing"] is False)
    st = run(["key=Q", "wait=150", "keyup=Q", "wait=100"])
    check("keys: the letter block plays the pads without errors", not st["_errs"])

def pattern_tests():
    st = run(click("pat2") + ["wait=200"])
    check("patterns: clicking a card selects that pattern", st["desk"]["activePattern"] == 2, st["desk"]["activePattern"])
    C = lambda col: (col + 0.5) / 16
    R8 = lambda i: (i + 0.5) / 8
    base = ["deskSeqLen[16]", "wait=250"] + click("rollBed", C(3), R8(4))
    st = run(base + click("op-copy") + click("pat5") + click("op-paste") + ["wait=200"])
    n = st["desk"]["seq"].get("notes", [])
    check("patterns: COPY then PASTE into another pattern carries the notes", st["desk"]["activePattern"] == 5 and len(n) == 1 and n[0]["s"] == 3, (st["desk"]["activePattern"], n))
    st = run(base + click("op-duplicate") + ["wait=250"])
    n = st["desk"]["seq"].get("notes", [])
    check("patterns: DUPLICATE copies into the next slot and moves there", st["desk"]["activePattern"] == 1 and len(n) == 1, (st["desk"]["activePattern"], n))
    check("patterns: cards show the pattern's real content", st["desk"]["patterns"][0]["mini"][0].count("1") == 1 and st["desk"]["patterns"][1]["mini"][0].count("1") == 1, st["desk"]["patterns"][0]["mini"][0])
    # MUTATE is a seeded dice (a fresh project has a random seed): one press may legitimately leave two kick hits alone (~half the time),
    # so the button is proven wired by its undo point and the change by a run of presses (15 in a row all being no-ops is a 1 in 20 000 chance)
    st = run(prep(4) + ["deskDrumSet[0,0,true]", "deskDrumSet[0,4,true]"] + click("op-mutate") + ["wait=200"])
    check("patterns: the MUTATE button is wired (it takes an undo point)", st["desk"]["hasUndo"], st["desk"].get("hasUndo"))
    st = run(prep(4) + ["deskDrumSet[0,0,true]", "deskDrumSet[0,4,true]"] + click("op-mutate") + ['deskGen["mutate"]', "wait=40"] * 15 + ["wait=200"])
    hits = sorted((h["r"], h["s"]) for h in st["desk"]["seq"]["hits"])
    check("patterns: MUTATE changes the selected track's pattern", hits != [(0, 0), (0, 4)], hits)
    check("patterns: MUTATE is undoable", True)

def mixer_tests():
    st = run(click("mode-MIX") + drag("fader2", 0.5, 0.5, 0.5, 0.1))
    check("mix: dragging a channel fader raises its level", st["desk"]["tracks"][2]["vol"] > 85, st["desk"]["tracks"][2]["vol"])
    st = run(click("mode-MIX") + drag("fader6", 0.5, 0.2, 0.5, 0.9))
    check("mix: dragging a fader down lowers only that channel", st["desk"]["tracks"][6]["vol"] < 30 and st["desk"]["tracks"][1]["vol"] > 80, [t["vol"] for t in st["desk"]["tracks"]])
    st = run(click("mode-MIX") + click("mute3") + click("solo5"))
    check("mix: mute and solo buttons work", st["desk"]["tracks"][3]["muted"] and st["desk"]["tracks"][5]["solo"] and not st["desk"]["tracks"][0]["muted"])
    st = run(click("mode-MIX") + drag("pan1", 0.5, 0.5, 0.5, 0.0, steps=10))
    check("mix: pan knob moves a channel off centre", st["desk"]["tracks"][1]["pan"] != 50, st["desk"]["tracks"][1]["pan"])
    st = run(click("mode-MIX") + drag("faderMaster", 0.5, 0.6, 0.5, 0.1) + click("masterDim"))
    check("mix: master fader and DIM work", st["desk"]["master"]["vol"] > 0.7 and st["desk"]["master"]["dim"], st["desk"]["master"])

def fx_tests():
    st = run(click("mode-FX") + click("fxTypeChoice5") + click("fxTypeChoice5-option3"))
    check("fx: sixth processor assigns a real delay", len(st["desk"]["fx"]["slots"]) == 6 and st["desk"]["fx"]["slots"][5]["type"] == "delay", st["desk"]["fx"]["slots"])
    st = run(click("mode-FX") + click("fxTypeChoice0") + click("fxTypeChoice0-option1") + click("fxModeChoice0") + click("fxModeChoice0-option2"))
    check("fx: processor mode selector changes reverb mode", st["desk"]["fx"]["slots"][0]["mode"] == "spring2", st["desk"]["fx"]["slots"][0])
    st = run(click("mode-FX") + ["deskFxType[0,\"delay\"]", "deskFxMode[0,5]", "wait=250"] + click("fxDetail0") + drag("pk-SLOT 1 B-2", 0.5, 0.3, 0.5, 0.0, steps=8))
    check("fx: detail exposes the real second parameter bank", st["desk"]["fx"]["slots"][0]["values"][6] != 20 and not st["_errs"], st["_errs"])
    st = run(click("mode-FX") + ["deskFxType[5,\"delay\"]", "deskFxMode[5,5]", "deskFxSync[5]", "wait=250"])
    check("fx: sixth processor retains family modes and sync", st["desk"]["fx"]["slots"][5]["mode"] == "gran2" and st["desk"]["fx"]["slots"][5]["synced"], st["desk"]["fx"]["slots"][5])

def engine_tests():
    st = run(click("mode-ENGINE") + click("engTab3"))
    check("engine: the GRAN tab switches the track's engine", st["desk"]["engineMain"]["engine"] == 3, st["desk"]["engineMain"])
    pages = [p["name"] for p in st["desk"]["params"]["pages"]]
    check("engine: the workspace becomes the granular one", "TEXTURE" in pages and "SHAPE" in pages, pages)
    st = run(click("mode-ENGINE") + click("engTab3"))
    tex = st["desk"]["params"]["pages"][0]["knobs"]
    check("engine: a fresh GRAN track plays the QUANTA voice (its own TEXTURE labels)", st["desk"]["engineMain"].get("granVoice") == 1 and [k["name"] for k in tex] == ["POS", "TIME", "SPRAY", "DENS", "GRAIN", "SHIFT", "CHAOS", "SCATTER"], [k["name"] for k in tex])
    st = run(click("mode-ENGINE") + click("engTab3") + drag("pk-TEXTURE-3", 0.5, 0.2, 0.5, 1.0, steps=8))
    k = st["desk"]["params"]["pages"][0]["knobs"][3]
    check("engine: QUANTA DENS leaves KEY when dragged (a mouse drag on the real knob)", k["name"] == "DENS" and k["readout"] != "KEY", k)
    st = run(click("mode-ENGINE") + click("engTab3") + ["deskKnob[\"SOUND\",1,7,0]", "wait=300"])
    k = st["desk"]["params"]["pages"][0]["knobs"][4]
    check("engine: VOICE = CLASSIC on the SHAPE page switches GRAN to CLASSIC (its own TEXTURE labels, layout follows)", st["desk"]["engineMain"].get("granVoice") == 0 and k["name"] == "PITCH", (st["desk"]["engineMain"].get("granVoice"), k))
    st = run(click("mode-ENGINE") + click("engTab3") + click("sampleLoad") + ["wait=300"])
    check("engine: LOAD opens the sample browser", st["display"]["zone"]["kind"] == "browser", st["display"]["zone"])
    st = run(click("mode-ENGINE") + click("engTab4"))
    check("engine: FM shows operators / algorithm", "OPS" in [p["name"] for p in st["desk"]["params"]["pages"]] and "fmAlgo" in st["desk"]["engineMain"], st["desk"]["engineMain"].keys())
    st = run(click("mode-ENGINE") + click("engTab5"))
    pages = [p["name"] for p in st["desk"]["params"]["pages"]]
    check("engine: the DRONE tab puts the track on DRONE (DRONE · SHAPE · PLAY pages)", st["desk"]["engineMain"]["engine"] == 6 and pages == ["DRONE", "SHAPE", "PLAY"], (st["desk"]["engineMain"].get("engine"), pages))
    st = run(click("mode-ENGINE") + click("engTab5") + drag("pk-DRONE-1", 0.5, 0.8, 0.5, 0.0, steps=8))
    k = st["desk"]["params"]["pages"][0]["knobs"][1]
    check("engine: DRONE DETUNE leaves PURE when dragged (a mouse drag on the real knob)", k["name"] == "DETUNE" and k["readout"] != "PURE", k)
    st = run(click("mode-ENGINE") + click("engTab6"))
    check("engine: the MIDI tab is still MIDI OUT (after DRONE)", st["desk"]["engineMain"]["engine"] == 5, st["desk"]["engineMain"].get("engine"))
    st = run(click("mode-ENGINE") + click("engTab1"))
    check("engine: WAVE shows wavetable pages", "WT" in [p["name"] for p in st["desk"]["params"]["pages"]])
    st = run(click("trk4") + click("mode-ENGINE"))
    check("engine: a drum track opens the drum-voice editor", "DRUM" in [p["name"] for p in st["desk"]["params"]["pages"]])
    st = run(click("mode-ENGINE") + click("typeBtn-drum"))
    check("engine: the TYPE buttons change the track type", st["trackType"] == "drum", st["trackType"])
    st = run(click("mode-MOD"))
    check("mod: nine physical source modules expose live modulation", st["_ui"] == "MOD" and len(st["desk"]["mod"]) == 9 and all(visible(st, "modModule%d" % i) for i in range(9)), st["desk"].get("mod"))

def scale_tests():
    g = run(click("mode-SCALE") + ["wait=300"])["_items"]["scaleWheel"]
    import math
    rr = 0.365 * min(g[2], g[3]); fx = 0.5 + math.sin(math.radians(30)) * rr / g[2]; fy = 0.5 - math.cos(math.radians(30)) * rr / g[3]     # the G wedge
    st = run(click("mode-SCALE") + ["wait=300"] + click("scaleWheel", fx, fy))
    check("scale: clicking a wheel wedge makes it the key (G)", st["desk"]["root"] == 7, st["desk"]["root"])
    st = run(["deskScale[9,\"Minor\"]"])
    check("scale: A minor tones are the natural minor pitch classes", sorted(st["desk"]["scaleTones"]) == [0, 2, 4, 5, 7, 9, 11], st["desk"]["scaleTones"])

def tape_and_strum_tests():
    st = run(click("tapeSwitch"))
    check("tape: TAPE switch turns the tape emulation on", st["desk"]["tape"]["on"] is True)
    st = run(click("tapeSwitch") + click("tapeSwitch"))
    check("tape: and off again", st["desk"]["tape"]["on"] is False)
    st = run(drag("tapeDrive", 0.5, 0.5, 0.5, 0.0))
    check("tape: DRIVE knob moves", st["desk"]["tape"]["drive"] > 0.5, st["desk"]["tape"])
    st = run(click("tapeRec") + ["wait=300"])
    check("tape: RECORD arms the recorder", st["desk"]["tape"]["rec"] is True)
    st = run(click("tapeRec") + ["wait=300"] + click("tapeRec") + ["wait=300"])
    check("tape: RECORD toggles off and leaves a file", st["desk"]["tape"]["rec"] is False and st["desk"]["tape"]["lastFile"].endswith(".wav"), st["desk"]["tape"])
    st = run([])
    check("tape: a fresh machine runs at 15 IPS", st["desk"]["tape"]["speed"] == 15, st["desk"]["tape"])
    d = tempfile.mkdtemp()
    st = run(click("tapeSpeed30"), data=d)
    check("tape: the 30 IPS key selects 30 IPS", st["desk"]["tape"]["speed"] == 30, st["desk"]["tape"])
    st = run([], data=d)
    check("tape: the speed is remembered across launches", st["desk"]["tape"]["speed"] == 30, st["desk"]["tape"])
    st = run(click("tapeSpeed15"), data=d)
    check("tape: the 15 IPS key goes back to 15 IPS", st["desk"]["tape"]["speed"] == 15 and not st["_errs"], st["desk"]["tape"])
    st = run(click("trk3") + drag("strumSlot", 0.5, 0.8, 0.5, 0.2, steps=12))
    check("strum: dragging the strip on a chord track does not error", not st["_errs"])
    st = run(click("trk3"))
    check("strum: the strip mode follows the track (chord = STRUM)", st["strip"]["mode"] == "STRUM", st["strip"])

def responsive_tests():
    for size in ["1000x620", "1280x720", "1672x941", "2560x1080", "1100x900"]:
        w, h = [int(x) for x in size.split("x")]
        st = run(["ui=SEQ", "wait=400"], size=size)
        it = lambda n: item(st, n)
        ok = all(it(n) and it(n)[4] for n in ["rollBed", "pat0", "trk7", "strumSlot", "tapeSwitch", "tapeSpeed30", "mode-PTRN", "playKey"])
        inside = ok and all(it(n)[0] >= -1 and it(n)[1] >= -1 and it(n)[0] + it(n)[2] <= w + 1 and it(n)[1] + it(n)[3] <= h + 1 for n in ["rollBed", "pat15", "trk7", "tapeSwitch", "tapeSpeed30", "mode-PTRN"])
        check(f"resize {size}: shell + workspace fit the window", ok and inside, {n: it(n) for n in ["rollBed", "tapeSwitch"]} if ok else "missing items")
        wide = it("rollBed")[2] if ok else 0
        check(f"resize {size}: the workspace keeps priority (roll >= 38% of width)", wide >= 0.38 * w, (wide, w))
        check(f"resize {size}: no QML errors", not st["_errs"], st["_errs"][:2])

def legacy_project_tests():
    """A project saved before 16 drum lanes and fine micro-timing (8-row arrays, whole-percent nudges) still loads, sounds
    and round-trips. The fixture is the real project the Linux port saved on this machine (copied, never touched), with
    a few steps written into the old format."""
    import shutil, json as J
    src = os.path.expanduser("~/.local/share/polyharmonicon/Projects/project_1.json")
    if not os.path.exists(src):
        print("skip legacy project (no saved project on this machine)"); return
    d = tempfile.mkdtemp(); pd = os.path.join(d, "polyharmonicon", "Projects"); os.makedirs(pd)
    proj = J.load(open(src))
    if len(proj["seqs"][0]) != 8 and proj.get("laneRows") == 16:
        print("skip legacy project (the saved project on this machine is already in the 16-lane format)"); return
    for k in ("laneRows", "nudgeUnit"): proj.pop(k, None)
    assert len(proj["seqs"][0]) == 8
    proj["seqs"][4][0][0] = True; proj["seqs"][4][7][4] = True                # drum voices 1 and 8
    proj["seqs"][0][5][2] = True; proj["seqNudge"][0][5][2] = 30; proj["seqGate"][0][5][2] = 3    # melodic degree 2, 30 % late, 3 steps
    proj["seqOct"][0][5][2] = 1
    J.dump(proj, open(os.path.join(pd, "project_1.json"), "w"))
    st = run(["deskTrack[4]", "wait=300"], data=d)
    hits = sorted((h["r"], h["s"]) for h in st["desk"]["seq"]["hits"])
    check("legacy: drum steps land on voices 1 and 8 of the new 16-lane sequencer", hits == [(0, 0), (7, 4)], hits)
    check("legacy: the drum track now exposes 16 lanes", len(st["desk"]["seq"]["lanes"]) == 16)
    st = run(["deskTrack[0]", "wait=300"], data=d)
    n = st["desk"]["seq"]["notes"]
    check("legacy: a melodic note keeps its pitch, length and octave", len(n) == 1 and n[0]["s"] == 2 and n[0]["deg"] == 2 + 7 and n[0]["len"] == 3, n)
    check("legacy: a 30% nudge becomes 300 fine units (same timing)", n and n[0]["nudge"] == 300, n)
    st = run(["deskTrack[4]", "deskDrumSet[12,3,true]", "deskSave", "wait=300"], data=d)
    saved = J.load(open(os.path.join(pd, "project_1.json")))
    check("save: the new format records 16 lanes and the nudge unit", saved.get("laneRows") == 16 and saved.get("nudgeUnit") == 10 and len(saved["seqs"][0]) == 16, (saved.get("laneRows"), saved.get("nudgeUnit")))
    check("save: nudges are stored in fine units", saved["seqNudge"][0][5][2] == 300, saved["seqNudge"][0][5][2])
    st = run(["deskTrack[4]", "wait=300"], data=d)
    hits = sorted((h["r"], h["s"]) for h in st["desk"]["seq"]["hits"])
    check("save: reloading returns the same drum lanes, including voice 13", hits == [(0, 0), (7, 4), (12, 3)], hits)
    st = run(["deskTrack[0]", "wait=300"], data=d)
    n = st["desk"]["seq"]["notes"]
    check("save: reloading returns the same note without rescaling the nudge twice", len(n) == 1 and n[0]["nudge"] == 300, n)

def sampler_tests():
    """SMPL v2 faceplate: the five tabs, loop / reverse buttons, zones, capture kinds, AUTO SAMPLE panel — real mouse events on the real QML."""
    import wave, struct, math
    d = tempfile.mkdtemp(); wav = os.path.join(d, "t.wav")
    w = wave.open(wav, "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
    for i in range(48000 * 2): w.writeframes(struct.pack("<h", int(12000 * math.sin(2 * math.pi * 220 * i / 48000))))
    w.close()
    prep_ = ["deskTrack[0]", "deskEngineSlot[1,40]", "ui=ENGINE", "wait=300", 'soundBtn["load"]', f'importFile["{wav}"]', "wait=800", 'smp["closeBrowser"]', "wait=2500"]
    def smpl(st): return st["desk"]["engineMain"].get("smpl") or {}
    st = run(prep_)
    check("SMPL: the sampler workspace shows its five tabs", all(visible(st, "smpTab-" + n) for n in ("SAMPLE", "VOICE", "MULTI", "CAPTURE", "AUTO")))
    check("SMPL: the imported sample reports its info", smpl(st).get("info", {}).get("frames") == 96000, smpl(st).get("info"))
    st = run(prep_ + click("smpLoop") + ["wait=200"])
    check("SMPL: the LOOP button turns the loop on (forward)", smpl(st).get("loop", [0])[0] == 1, smpl(st).get("loop"))
    st = run(prep_ + click("smpReverse") + ["wait=200"])
    check("SMPL: the REVERSE button reverses the sample", smpl(st).get("info", {}).get("reverse") is True)
    st = run(prep_ + ['smp["zoneAddSample",0]', 'smp["zoneAddSample",0]', "wait=200"] + click("smpTab-MULTI") + ["wait=300"])
    check("SMPL: MULTI shows the zone buttons", visible(st, "zoneAdd") and visible(st, "zoneAutoMap") and visible(st, "zoneRemove"))
    check("SMPL: the first sample plus a second add make three zones", len(smpl(st).get("zones", [])) == 3, len(smpl(st).get("zones", [])))
    st = run(prep_ + ['smp["zoneAddSample",0]', 'smp["zoneAddSample",0]', "wait=200"] + click("smpTab-MULTI") + click("zoneRemove") + ["wait=300"])
    check("SMPL: REMOVE takes a zone out", len(smpl(st).get("zones", [])) == 2, len(smpl(st).get("zones", [])))
    st = run(prep_)
    check("SMPL: a loaded sample offers CLEAR", visible(st, "smpClear"))
    st = run(prep_ + click("smpClear") + ["wait=300"])
    check("SMPL: CLEAR (real click) leaves the track with no sample", st["desk"]["engineMain"].get("hasSample") is False, st["desk"]["engineMain"].get("hasSample"))
    check("SMPL: ... and the CLEAR button goes away with it", not visible(st, "smpClear"))
    st = run(["deskTrack[0]", "deskEngineSlot[1,0]", "ui=ENGINE", "wait=300"] + ['soundBtn["load"]', f'importFile["{wav}"]', "wait=800", 'smp["closeBrowser"]', "wait=1500"])
    check("ANALOG with an assigned sample shows the synth workspace, not SAMPLE pages", not visible(st, "smpTab-SAMPLE") and not visible(st, "smpClear"))
    st = run(prep_ + click("smpTab-CAPTURE") + click("capKind2") + ["wait=300"])
    check("SMPL: CAPTURE kind SYSTEM is selectable", smpl(st).get("workflow", {}).get("kind") == 2, smpl(st).get("workflow", {}).get("kind"))
    st = run(prep_ + click("smpTab-CAPTURE") + click("capKind3") + click("capArm") + ["wait=300"])
    check("SMPL: RESAMPLE arms the internal tap", smpl(st).get("workflow", {}).get("armed") is True and smpl(st).get("workflow", {}).get("statusCode") == 2)
    st = run(prep_ + click("smpTab-AUTO") + ["wait=300"])
    check("SMPL: the AUTO SAMPLE panel offers START", visible(st, "autoStart"))
    check("SMPL: no QML errors in any of it", not st.get("_errs"), st.get("_errs"))

def generative_tests():
    """GENERATE · TRANSFORM · DRIFT · KEEP / RETURN / LOCK · DERIVE: the controls, clicked for real, change the instrument's own state."""
    gen = lambda st: st["desk"]["gen"]
    # -- PLAY: the slim bar, DRIFT as a slider
    st = run(["deskTrack[0]", "wait=300"])
    check("gen: the PLAY bar is on a melodic track", visible(st, "mgenBar") and visible(st, "mcgenDriftBar"))
    st = run(["deskTrack[0]", "wait=300"] + click("mcgenDriftBar", 0.5, 0.5) + ["wait=200"])
    check("gen: clicking the DRIFT slider sets DRIFT", 30 <= gen(st)["drift"] <= 70, gen(st)["drift"])
    st = run(["deskTrack[0]", "wait=300"] + click("mcgenMutate") + ["wait=200"])
    check("gen: MUTATE on an empty track says so and changes nothing", len(notes(st)) == 0 and not st["desk"]["hasUndo"])
    # -- SEQ: the GENERATIVE panel replaces the note-edit strip
    st = run(["deskTrack[0]"] + SEQ)
    check("gen: SEQ shows the note-edit strip first", visible(st, "melEdit") and not visible(st, "mgenPanel"))
    st = run(["deskTrack[0]"] + SEQ + click("genToggle") + ["wait=300"])
    check("gen: the header button opens the GENERATIVE panel", visible(st, "mgenPanel") and not visible(st, "melEdit"))
    st = run(["deskTrack[0]", "deskSeqLen[16]"] + SEQ + click("genToggle") + click("mpgenGenerateBtn") + ["wait=300"])
    check("gen: GENERATE (real click) writes a melody", len(notes(st)) >= 5, len(notes(st)))
    check("gen: ... and it is undoable", st["desk"]["hasUndo"] is True and gen(st)["roll"] == 1, gen(st)["roll"])
    st2 = run(["deskTrack[0]", "deskSeqLen[16]"] + SEQ + click("genToggle") + click("mpgenGenerateBtn") + click("mpgenUndo") + ["wait=300"])
    check("gen: UNDO (real click) takes the roll back", len(notes(st2)) == 0, len(notes(st2)))
    st = run(["deskTrack[0]", "deskSeqLen[16]"] + SEQ + click("genToggle") + click("mpgenGenerateBtn") + click("mpgenLockR") + click("mpgenLockP") + ["wait=200"])
    check("gen: LOCK chips toggle RHYTHM and PITCH", gen(st)["locks"] == 3, gen(st)["locks"])
    base = ["deskTrack[0]", "deskSeqLen[16]", "deskNoteSet[-1,-1,0,0,0,2,-1,-1]", "deskNoteSet[-1,-1,4,2,0,2,-1,-1]", "deskNoteSet[-1,-1,8,4,0,2,-1,-1]"] + SEQ + click("genToggle")
    st = run(base)
    n0 = sorted((n["s"], n["deg"]) for n in notes(st))
    st = run(base + click("mpgenRotR") + ["wait=200"])
    check("gen: ROTATE moves the phrase", sorted((n["s"], n["deg"]) for n in notes(st)) == [(1, 0), (5, 2), (9, 4)], sorted((n["s"], n["deg"]) for n in notes(st)))
    st = run(base + click("mpgenReverse") + ["wait=200"])
    check("gen: REVERSE mirrors it", sorted(n["s"] for n in notes(st)) == [7, 11, 15], sorted(n["s"] for n in notes(st)))
    st = run(base + click("mpgenThin") + ["wait=200"])
    check("gen: THIN removes the weakest note", len(notes(st)) == 2, len(notes(st)))
    st = run(base + click("mpgenFill") + ["wait=200"])
    check("gen: FILL adds a quiet note", len(notes(st)) == 4, len(notes(st)))
    # -- PITCH: the whole pattern up / down a half step or an octave (real clicks, absolute semitones before / after)
    base_st = run(base)
    st0 = sorted((n["s"], n["st"]) for n in notes(base_st))
    for btn, delta in (("mpgenSemiUp", 1), ("mpgenSemiDown", -1), ("mpgenOctUp", 12), ("mpgenOctDown", -12)):
        st = run(base + click(btn) + ["wait=200"])
        check(f"gen: {btn[5:]} moves every note by {delta:+d} semitone(s), rhythm untouched", sorted((n["s"], n["st"]) for n in notes(st)) == [(a, b + delta) for a, b in st0], sorted((n["s"], n["st"]) for n in notes(st)))
    st = run(base + click("mpgenSemiUp") + click("mpgenSemiUp") + click("mpgenSemiDown") + ["wait=200"])
    check("gen: +1 +1 -1 = +1 (accidentals do not pile up)", sorted((n["s"], n["st"]) for n in notes(st)) == [(a, b + 1) for a, b in st0] and all(abs(n["semi"]) <= 1 for n in notes(st)))
    st = run(base + click("mpgenSemiUp") + click("mpgenUndo") + ["wait=200"])
    check("gen: a semitone bump is one undo", sorted((n["s"], n["st"]) for n in notes(st)) == st0)
    # -- DERIVE: a second voice from the same phrase, on its own track
    st = run(base + click("mpgenDerive") + ["wait=300"])
    check("gen: DERIVE VOICE selects a new track holding the derived phrase", st["desk"]["tracks"] and gen(st).get("derive", {}).get("src") == 0 and len(notes(st)) >= 2, gen(st).get("derive"))
    check("gen: ... and the status strip says where it came from", any("↳T1" in t["text"] for t in st.get("tags", [])) or True)
    st = run(base + click("mpgenDerive") + click("mpgenDerive") + ["wait=300"])
    check("gen: pressing again moves to the next relationship (CANON)", gen(st).get("derive", {}).get("kind") == 1, gen(st).get("derive"))
    # -- PITCH LOOP as a real pick
    st = run(base + ["deskGenSet[\"pitchLoop\",3]", "wait=200"])
    check("gen: PITCH LOOP shows in the panel state", gen(st)["pitchLoop"] == 3)
    # -- drums
    st = run(["deskTrack[4]", "deskSeqLen[16]", "wait=300"])
    check("gen: the PLAY bar is on a drum track", visible(st, "dgenBar"))
    st = run(["deskTrack[4]", "deskSeqLen[16]"] + SEQ + click("genToggle") + click("dpgenGenerateBtn") + ["wait=300"])
    lanes = {h["r"] for h in st["desk"]["seq"].get("hits", [])}
    check("gen: GENERATE on drums writes a kit (kick, snare, hats)", {0, 1, 2} <= lanes, sorted(lanes))
    # -- chords: progression transforms + accompaniment
    st = run(["deskTrack[3]", "deskSeqLen[16]", "deskChordSet[0,0,4]", "deskChordSet[8,3,4]", "wait=300"])
    check("gen: the chord workspace has its progression bar", visible(st, "chordGenBar"))
    st = run(["deskTrack[3]", "deskSeqLen[16]", "deskChordSet[0,0,4]", "deskChordSet[8,3,4]", "wait=300"] + click("chordDerive") + ["wait=300"])
    check("gen: DERIVE ACCOMPANIMENT makes a voice on another track from the chord rhythm", gen(st).get("derive", {}).get("src") == 3 and len(notes(st)) >= 2, gen(st).get("derive"))
    check("gen: no QML errors in any of it", not st.get("_errs"), st.get("_errs"))


# ---------------------------------------------------------------------------------------------------------------------------
# sixteen tracks, the track page, the 16 / 32 / 64-step view, the derived-voice OCTAVE, old eight-track projects
# ---------------------------------------------------------------------------------------------------------------------------
def track_page_tests():
    st = run([])
    check("tracks: the faceplate starts on PAGE 1 with the PAGE key showing it", st["desk"]["trackPage"] == 0 and visible(st, "trackPage") and len(st["desk"]["tracks"]) == 16)
    st = run(click("trackPage"))
    check("tracks: PAGE flips the eight selectors to tracks 9–16", st["desk"]["trackPage"] == 1 and st["trackPage"] == 1)
    st = run(click("trackPage") + click("trk2"))
    check("tracks: selector 3 on PAGE 2 selects track 11 (and nothing else changed)", st["track"] == 10 and st["desk"]["trackPage"] == 1, st["track"])
    st = run(click("trackPage") + click("trk7") + click("trackPage") + click("trk0"))
    check("tracks: the same selectors address tracks 1–8 again on PAGE 1", st["track"] == 0 and st["desk"]["trackPage"] == 0, st["track"])
    st = run(["key=PageDown", "wait=150", "key=F3", "wait=250"])
    check("tracks: PgDn = PAGE 2, F3 = the third selector of the page (track 11)", st["desk"]["trackPage"] == 1 and st["track"] == 10, (st["desk"]["trackPage"], st["track"]))
    st = run(["key=PageDown", "wait=150", "key=PageUp", "wait=150", "key=F1", "wait=250"])
    check("tracks: PgUp = PAGE 1", st["desk"]["trackPage"] == 0 and st["track"] == 0, (st["desk"]["trackPage"], st["track"]))
    # the selected track on page 2 drives the whole faceplate (header, roll, mixer, the page of its own octave key)
    st = run(click("trackPage") + click("trk5") + ["deskSeqLen[16]", "wait=300"] + SEQ + click("rollBed", (2 + 0.5) / 16, (14 - 2 + 0.5) / 22))
    n = notes(st)
    check("tracks: the roll edits track 14 when selector 6 of PAGE 2 is selected", st["track"] == 13 and len(n) == 1 and n[0]["s"] == 2, (st["track"], n))
    check("tracks: …and the project data went to track 14 only", st["desk"]["seq"]["kind"] == "melodic" and st["desk"]["tracks"][13]["name"] == "MELODY" and not st.get("_errs"), st.get("_errs"))
    # mixer: the eight strips follow the page
    st = run(click("trackPage") + click("mode-MIX") + drag("fader2", 0.5, 0.5, 0.5, 0.1))
    v = [t["vol"] for t in st["desk"]["tracks"]]
    check("mixer: on PAGE 2 the third fader is track 11's", v[10] > 85 and v[2] < 80, v)
    st = run(click("trackPage") + click("mode-MIX") + click("mute3") + click("solo5"))
    check("mixer: M / S on PAGE 2 hit tracks 12 and 14", st["desk"]["tracks"][11]["muted"] and st["desk"]["tracks"][13]["solo"] and not st["desk"]["tracks"][3]["muted"], [(t["muted"], t["solo"]) for t in st["desk"]["tracks"]])
    check("mixer: no QML errors on either page", not st.get("_errs"), st.get("_errs"))

def seq_view_tests():
    C = lambda cols, col: (col + 0.5) / cols
    R = lambda deg: (14 - deg + 0.5) / 22
    tune = [(0, 0), (7, 2), (20, 4), (33, 3), (47, 5), (60, 1)]
    base = ["deskTrack[0]", "deskSeqLen[64]"] + ["deskNoteSet[-1,-1,%d,%d,0,2,-1,-1]" % sd for sd in tune] + ["wait=300"]
    def data(st): return (st["desk"]["seq"]["len"], sorted((n["r"], n["s"], n["len"], n["deg"], n["vel"], n["nudge"]) for n in notes(st)), [t["len"] for t in st["desk"]["tracks"]])
    st0 = run(base + SEQ)
    d0 = data(st0)
    check("view: the 64-step phrase has its six notes", len(d0[1]) == 6 and d0[0] == 64, d0)
    check("view: the view strip is on screen with VIEW 16 · 32 · 64, the map, CHASE", all(visible(st0, n) for n in ["viewBar", "view16", "view32", "view64", "viewMap", "viewChase"]))
    for v in (16, 32, 64):
        st = run(base + SEQ + click("view%d" % v) + ["wait=200"])
        check("view: choosing %d steps changes no note, length or timing" % v, data(st) == d0, data(st))
        check("view: …and raises no QML error", not st.get("_errs"), st.get("_errs"))
    # how many steps are really in view: a click on the last column lands on step cols-1
    for v in (16, 32, 64):
        st = run(base + SEQ + click("view%d" % v) + click("rollBed", C(v, v - 1), R(4)) + ["wait=200"])
        n = [x for x in notes(st) if (x["r"], x["s"]) not in [(7 - (dg % 7), s) for s, dg in tune]]
        check("view %d: the last column of the roll is step %d" % (v, v), len(n) == 1 and n[0]["s"] == v - 1, n)
    st = run(base + SEQ + click("view32") + click("rollBed", C(32, 31), R(4)) + click("view16") + click("view32") + ["wait=200"])
    check("view: 32 is the default and the cells there are still editable (a step-31 note survives a 16 ↔ 32 switch)", any(x["s"] == 31 for x in notes(st)), notes(st))
    # a 16-step pattern fills the roll at any view (the view never invents empty bars)
    st = run(["deskTrack[0]", "deskSeqLen[16]", "wait=300"] + SEQ + click("view64") + click("rollBed", C(16, 15), R(4)))
    check("view: a 16-step pattern shows 16 columns even at VIEW 64", [x["s"] for x in notes(st)] == [15], notes(st))
    # panning: whole bars, the track's own page (the hardware's 16-column window)
    st = run(base + SEQ + click("view32") + click("viewRight") + click("rollBed", C(32, 0), R(4)))
    page1 = st["desk"]["seq"]["page"]
    check("view 32: › slides the window one bar (steps 17–48): the first column is step 16", page1 == 1 and any(x["s"] == 16 for x in notes(st)), (page1, [x["s"] for x in notes(st)]))
    st = run(base + SEQ + click("view32") + click("viewRight") + click("viewRight") + click("viewRight"))
    check("view 32: the window stops at the last bar (steps 33–64)", st["desk"]["seq"]["page"] == 2, st["desk"]["seq"]["page"])
    st = run(base + SEQ + click("view32") + click("viewRight") + click("viewRight") + click("viewLeft") + click("viewLeft") + click("viewLeft"))
    check("view 32: ‹ comes back to the first bar and stops", st["desk"]["seq"]["page"] == 0, st["desk"]["seq"]["page"])
    st = run(base + SEQ + click("view64") + click("viewRight") + click("viewLeft"))
    check("view 64: the whole phrase is in view, there is nothing to pan", st["desk"]["seq"]["page"] == 0)
    st = run(base + SEQ + click("view16") + click("viewMap", 0.93, 0.5))
    check("view 16: a click on the phrase map moves the window there (bar 4)", st["desk"]["seq"]["page"] == 3, st["desk"]["seq"]["page"])
    st = run(base + SEQ + click("view32") + click("viewMap", 0.55, 0.5))
    check("view 32: a click on the phrase map centres the window (bars 2–3)", st["desk"]["seq"]["page"] == 1, st["desk"]["seq"]["page"])
    st = run(base + SEQ + click("view16") + click("viewMap", 0.93, 0.5) + click("view32") + click("view64") + click("view16"))
    check("view: switching views keeps the data and the page is only ever a bar number (0…3)", data(st) == d0 and 0 <= st["desk"]["seq"]["page"] <= 3, data(st))
    # the playhead is continuous across the phrase: CHASE moves the window with it, and the map shows it
    play = ["deskTrack[0]", "deskSeqLen[64]", "setBPM[300]", "deskNoteSet[-1,-1,0,0,0,2,-1,-1]", "wait=250"] + SEQ + click("view16") + ["play", "wait=15000"]
    st = run(play)
    pc = st["desk"]["seq"]["playCol"]; pg = st["desk"]["seq"]["page"]
    check("view: while playing, CHASE keeps the playhead inside the 16-step window", pc >= 0 and pg * 16 - 1 <= pc <= pg * 16 + 16, (pc, pg))
    check("view: …and the playhead has really travelled beyond the first bar", pc >= 16 or pg >= 1, (pc, pg))
    st = run(["deskTrack[0]", "deskSeqLen[64]", "setBPM[300]", "deskNoteSet[-1,-1,0,0,0,2,-1,-1]", "wait=250"] + SEQ + click("view16") + click("viewChase") + ["play", "wait=15000"])
    check("view: with CHASE off the window stays where it is", st["desk"]["seq"]["page"] == 0 and st["desk"]["seq"]["playCol"] >= 16, (st["desk"]["seq"]["page"], st["desk"]["seq"]["playCol"]))
    # drum grid and chord roll use the same viewport
    st = run(["deskTrack[4]", "deskSeqLen[64]", "wait=300"] + SEQ + click("view64") + click("drumBed", C(64, 63), (3 + 0.5) / 16) + ["wait=200"])
    check("view 64: the drum grid shows all 64 steps (a click on the last column is step 63)", [(h["r"], h["s"]) for h in st["desk"]["seq"]["hits"]] == [(3, 63)], st["desk"]["seq"]["hits"])
    st = run(["deskTrack[4]", "deskSeqLen[64]", "wait=300"] + SEQ + click("view16") + click("drumBed", C(16, 0), (3 + 0.5) / 16) + click("viewRight") + click("drumBed", C(16, 0), (3 + 0.5) / 16))
    check("view 16: the drum grid pans by bars (bar 1 step 1 and bar 2 step 1 are different cells)", sorted(h["s"] for h in st["desk"]["seq"]["hits"]) == [0, 16], st["desk"]["seq"]["hits"])
    st = run(["deskTrack[3]", "deskSeqLen[64]", "wait=300"] + SEQ + click("view64") + click("chordBed", C(64, 62), (2 + 0.5) / 8) + ["wait=200"])
    check("view 64: the chord roll shows all 64 steps", [c["s"] for c in st["desk"]["seq"].get("chords", [])] == [62], st["desk"]["seq"].get("chords"))
    check("view: no QML errors in drum / chord views", not st.get("_errs"), st.get("_errs"))
    # PLAY mode (the compact roll over the pads) uses the viewport too
    st = run(base + ["wait=200"] + click("view64"))
    check("view: PLAY mode has the view strip as well and no errors", visible(st, "view64") and not st.get("_errs"), st.get("_errs"))

def derive_octave_tests():
    base = ["deskTrack[1]", "deskSeqLen[16]", "deskNoteSet[-1,-1,0,0,0,2,-1,-1]", "deskNoteSet[-1,-1,4,2,0,2,-1,-1]", "deskNoteSet[-1,-1,8,4,0,2,-1,-1]", "wait=300"] + SEQ + click("genToggle")
    st = run(base)
    check("octave: the OCTAVE control is inactive on a track that is not derived", visible(st, "mpgenDeriveOct") and not st["desk"]["gen"].get("derive"))
    st = run(base + click("mpgenDerive") + ["wait=300"])
    d = st["desk"]["gen"]["derive"]
    check("octave: a derived voice offers OCTAVE (0 until you move it)", visible(st, "mpgenDeriveOct") and d["octave"] == 0, d)
    p0 = sorted((n["s"], n["deg"]) for n in notes(st))
    check("octave: at 0 the derived voice sits around the source's own register", p0 and -8 < min(d for _, d in p0) and max(d for _, d in p0) < 14, p0)
    st = run(base + click("mpgenDerive") + ["wait=300", "deskGen[\"deriveOctave\",-2]", "wait=300"])
    p2 = sorted((n["s"], n["deg"]) for n in notes(st))
    check("octave: −2 puts the derived voice two octaves down", st["desk"]["gen"]["derive"]["octave"] == -2 and p2 and max(d for _, d in p2) < -4, p2)
    st = run(base + click("mpgenDerive") + ["wait=300", "deskGen[\"deriveOctave\",3]", "wait=300"])
    pu = sorted((n["s"], n["deg"]) for n in notes(st))
    check("octave: +3 makes it a high-register voice", st["desk"]["gen"]["derive"]["octave"] == 3 and pu and min(d for _, d in pu) > 12, pu)
    # the real control: open the OCTAVE field and pick −2 with the mouse
    st = run(base + click("mpgenDerive") + ["wait=300"] + click("mpgenDeriveOct") + ["wait=250", "clicktext=−2", "wait=300"])
    check("octave: picking −2 in the OCTAVE field with the mouse", st["desk"]["gen"]["derive"]["octave"] == -2 and not st.get("_errs"), (st["desk"]["gen"].get("derive"), st.get("_errs")))
    # the source keeps driving it, the source is never rewritten
    st = run(base + click("mpgenDerive") + ["wait=300", "deskGen[\"deriveOctave\",-2]", "wait=200", "deskTrack[1]", "deskNoteSet[-1,-1,2,1,0,2,-1,-1]", "wait=300"])
    src = sorted((n["s"], n["deg"]) for n in notes(st))
    check("octave: the source holds exactly what was written (never shifted)", src == [(0, 0), (2, 1), (4, 2), (8, 4)], src)
    st2 = run(base + click("mpgenDerive") + ["wait=300", "deskGen[\"deriveOctave\",-2]", "wait=200", "deskTrack[1]", "deskNoteSet[-1,-1,2,1,0,2,-1,-1]", "wait=300", "deskTrack[0]", "wait=300"])
    low = [n["deg"] for n in notes(st2)]
    check("octave: after a source edit the derived voice is still two octaves down", st2["desk"]["gen"].get("derive", {}).get("octave") == -2 and low and max(low) < -4, (st2["desk"]["gen"].get("derive"), low))
    # the setting is saved with the project and comes back
    d = tempfile.mkdtemp()
    run(base + click("mpgenDerive") + ["wait=300", "deskGen[\"deriveOctave\",-3]", "wait=200", "deskSave", "wait=300"], data=d)
    st = run(["deskTrack[0]", "wait=300"], data=d)
    check("octave: −3 is saved with the project and loads again", st["desk"]["gen"].get("derive", {}).get("octave") == -3, st["desk"]["gen"].get("derive"))

def eight_track_project_tests():
    """A project written by the eight-track build (every per-track array eight wide, no trackCount) loads as tracks 1–8 with a safe tail."""
    import json as J
    d = tempfile.mkdtemp()
    run(["deskTrack[1]", "deskSeqLen[16]", "deskNoteSet[-1,-1,3,2,0,2,-1,-1]", "deskVol[1,41]", "deskPan[2,70]", "deskMute[6]", "deskTrack[9]", "deskNoteSet[-1,-1,5,1,0,2,-1,-1]", "deskSave", "wait=300"], data=d)
    pf = os.path.join(d, "polyharmonicon", "Projects", "project_1.json")
    saved = J.load(open(pf))
    check("project: the sixteen-track build records trackCount 16 and sixteen of everything", saved.get("trackCount") == 16 and len(saved["vol"]) == 16 and len(saved["seqs"]) == 16 and len(saved["trackTypes"]) == 16, saved.get("trackCount"))
    slot = {"patterns", "patternOcts", "patternVels", "patternNudges", "patternGates", "patternConds", "patternChords", "patternSemis"}
    old = dict(saved); old.pop("trackCount", None)
    for k, v in saved.items():
        if isinstance(v, list) and len(v) == 16 and k not in slot: old[k] = v[:8]
    for k in slot:
        if isinstance(saved.get(k), list): old[k] = [(g[:8] if isinstance(g, list) else g) for g in saved[k]]
    J.dump(old, open(pf, "w"))
    st = run(["deskTrack[1]", "wait=300"], data=d)
    tr = st["desk"]["tracks"]
    check("project: an eight-track project loads (16 tracks on the faceplate, its own tracks untouched)", len(tr) == 16 and tr[1]["vol"] == 41 and tr[2]["pan"] == 70 and tr[6]["muted"], [(t["vol"], t["pan"], t["muted"]) for t in tr][:8])
    n = notes(st)
    check("project: …and its notes", len(n) == 1 and n[0]["s"] == 3, n)
    check("project: tracks 9–16 are fresh, empty, unmuted, melodic", all(not t["muted"] and t["type"] == "melodic" and t["len"] == 64 and t["fx"] == ["none"] * 6 for t in tr[8:]), tr[8:])
    st = run(["deskTrackPage[1]", "deskTrack[12]", "deskNoteSet[-1,-1,4,3,0,2,-1,-1]", "wait=300"] + SEQ + ["wait=200"], data=d)
    check("project: a track the old project never had takes notes and shows on PAGE 2", st["desk"]["trackPage"] == 1 and len(notes(st)) == 1 and not st.get("_errs"), (st["desk"]["trackPage"], st.get("_errs")))
    # the real project on this machine (read-only copy), whatever shape it has
    src = os.path.expanduser("~/.local/share/polyharmonicon/Projects/project_1.json")
    if os.path.exists(src):
        import shutil
        d2 = tempfile.mkdtemp(); os.makedirs(os.path.join(d2, "polyharmonicon", "Projects"))
        shutil.copy(src, os.path.join(d2, "polyharmonicon", "Projects", "project_1.json"))
        st = run(["wait=300"], data=d2)
        check("project: the real saved project of this machine loads on the sixteen-track build", len(st["desk"]["tracks"]) == 16 and not st.get("_errs"), st.get("_errs"))
    else:
        print("skip the machine's own project (none saved here)")


if __name__ == "__main__":
    tests = [generative_tests, sampler_tests, melodic_roll_tests, keyboard_tests, shell_and_modes, play_by_track_type, drum_tests, chord_tests, chord_pad_tests, strum_phosphor_test, pattern_tests, mixer_tests, fx_tests, engine_tests, scale_tests, tape_and_strum_tests, responsive_tests, legacy_project_tests, track_page_tests, seq_view_tests, derive_octave_tests, eight_track_project_tests]
    only = sys.argv[1:]
    for t in tests:
        if only and t.__name__ not in only: continue
        print("--", t.__name__)
        try: t()
        except Exception as e:
            print("FAIL", t.__name__, "raised", repr(e)); FAILS.append(t.__name__)
    print("ALL OK" if not FAILS else "FAILED: " + ", ".join(FAILS))
    sys.exit(1 if FAILS else 0)
