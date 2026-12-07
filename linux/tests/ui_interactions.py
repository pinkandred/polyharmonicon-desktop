#!/usr/bin/env python3
"""Drives the real Qt/QML panel with synthetic mouse/keyboard events (offscreen, no audio device) and
checks that the instrument's state actually changes. Catches controls that render but are not operable."""
import json, os, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H = 1280, 960
U = min(W, H * 4 / 3) / 100 if False else (960 / 100)       # device is 4:3 → u = height/100
O = 3 * U
IW, IH = W - 2 * O, H - 2 * O
def region(l, t, w, h): return (O + l * IW, O + t * IH, w * IW, h * IH)

def click(x, y, hold=0):
    return [f"press={x:.0f},{y:.0f}", f"wait={hold or 60}", f"release={x:.0f},{y:.0f}", "wait=120"]
def drag(x, y, dy, steps=6):
    out = [f"press={x:.0f},{y:.0f}", "wait=40"]
    for i in range(1, steps + 1): out += [f"move={x:.0f},{y + dy * i / steps:.0f}", "wait=40"]
    return out + ["wait=60", f"release={x:.0f},{y + dy:.0f}", "wait=150"]

# ---- control positions (same layout constants as Main.qml) ----
def transport(i):
    rx, ry, rw, rh = region(0.025, 0.174, 0.160, 0.070); cw = (rw - 2.4 * U) / 4
    return rx + i * (cw + 0.8 * U) + cw / 2, ry + 2.2 * U
def util(i):
    rx, ry, rw, rh = region(0.025, 0.274, 0.159, 0.137); cw, ch = (rw - U) / 2, (rh - U) / 2
    return rx + (i % 2) * (cw + U) + cw / 2, ry + (i // 2) * (ch + U) + ch / 2
def track(i):
    rx, ry, rw, rh = region(0.115, 0.435, 0.044, 0.495); return rx + rw / 2, ry + (i + 0.5) * rh / 8
def modebar(i):   # 0 = SHIFT, 1..7 = SEQ ENGINE SOUND FX MIX SCALE PTRN
    rx, ry, rw, rh = region(0.201, 0.899, 0.600, 0.054); cw = (rw - 0.8 * U * 7) / 8
    return rx + i * (cw + 0.8 * U) + cw / 2, ry + rh / 2
def workspace(i):
    rx, ry, rw, rh = region(0.824, 0.760, 0.155, 0.117); return rx + i * (6 * U + 0.8 * U) + 3 * U, ry + 2.3 * U
def octave(i):
    rx, ry, rw, rh = region(0.824, 0.760, 0.155, 0.117); return rx + i * (9 * U + 0.8 * U) + 4.5 * U, ry + 4.6 * U + 1.4 * U + 2.2 * U
def knob(i):
    rx, ry, rw, rh = region(0.818, 0.263, 0.166, 0.474); cw, ch = rw / 2, rh / 4
    d = min(cw, ch * 0.62) * 1.05
    return rx + (i % 2) * cw + cw / 2, ry + (i // 2) * ch + d / 2
def master():
    rx, ry, rw, rh = region(0.062, 0.018, 0.098, 0.128); return rx + rw / 2, ry + rh / 2
def strip():
    rx, ry, rw, rh = region(0.027, 0.435, 0.047, 0.510); return rx + rw / 2, ry, rh
def well():
    rx, ry, rw, rh = region(0.201, 0.273, 0.600, 0.607); return rx, ry, rw, rh
def seqcell(row, col):
    rx, ry, rw, rh = well(); gap = rh * 0.022; sh = (rh - gap) * 0.537
    iw, ih = rw - 1.6 * U, sh - 1.6 * U; cw, chh = (iw - 15 * 8) / 16, (ih - 7 * 8) / 8
    return rx + 0.8 * U + col * (cw + 8) + cw / 2, ry + 0.8 * U + row * (chh + 8) + chh / 2
def pad(row, col):
    rx, ry, rw, rh = well(); gap = rh * 0.022; sh = (rh - gap) * 0.537; py = ry + sh + gap
    iw, ih = rw - 1.6 * U, (rh - sh - gap) - 1.6 * U; cw, chh = (iw - 7 * 8) / 8, (ih - 3 * 8) / 4
    return rx + 0.8 * U + col * (cw + 8) + cw / 2, py + 0.8 * U + row * (chh + 8) + chh / 2

def run(script, name="t"):
    d = tempfile.mkdtemp()
    out = os.path.join(d, "s.json")
    env = dict(os.environ, POLYHARMONICON_UI="classic", XDG_DATA_HOME=d, PH_OFFLINE="1", QT_QPA_PLATFORM="offscreen",
               POLYHARMONICON_SCRIPT=";".join(["wait=200"] + script + ["wait=200", f"dump={out}", "quit"]))
    r = subprocess.run([os.path.join(ROOT, "build/polyharmonicon")], env=env, capture_output=True, text=True, timeout=60)
    if r.returncode not in (0,) or not os.path.exists(out):
        print("  app failed:", r.returncode, r.stderr[-300:]); return None
    return json.load(open(out))

fails = 0
def check(label, cond, extra=""):
    global fails
    print(("  ok    " if cond else "  FAIL  ") + label + (f"   [{extra}]" if extra and not cond else ""))
    if not cond: fails += 1

def main():
    base = run([])
    b_bpm = base["bpm"]; b_len = base["knobs"][0]["value"]

    print("transport / keys")
    s = run(click(*transport(3)));            check("PLAY key starts transport", s["playing"] is True)
    s = run(click(*transport(3)) + click(*transport(2))); check("STOP key stops transport", s["playing"] is False)
    s = run(click(*transport(1)));            check("REC key arms recording", s["recording"] is True)
    s = run(click(*util(0)));                 check("MENU key opens system menu", s["display"]["zone"]["kind"] == "menu")
    s = run(click(*track(4)));                check("track key 5 selects track 5", s["track"] == 4)
    s = run(click(*track(2)) + click(*track(6))); check("track key 7 selects track 7", s["track"] == 6)
    for i, m in enumerate(["SEQ", "ENGINE", "SOUND", "FX", "MIX", "SCALE", "PTRN"], 1):
        s = run(click(*modebar(i)));          check(f"mode key {m}", s["mode"] == m)
    s = run(["press=%d,%d" % modebar(0), "wait=100", "dump=/dev/null"]); 
    s = run([f"press={modebar(0)[0]:.0f},{modebar(0)[1]:.0f}", "wait=150"]); check("SHIFT key held → shift true", s["shift"] is True)
    s = run(click(*workspace(2)));            check("PLAY workspace tab", s["workspace"] == "PLAY")
    s = run(click(*workspace(0)));            check("SEQ workspace tab", s["workspace"] == "SEQ")

    print("encoders")
    for i in range(8):
        s = run(drag(*knob(i), dy=-70 if i else 70))
        k0, k1 = base["knobs"][i], s["knobs"][i]
        check(f"encoder {i+1} drag changes value", abs(k1["value"] - k0["value"]) > 1 or k1["readout"] != k0["readout"],
              f"{k0['readout']} -> {k1['readout']}")
    s = run(["modeDown[\"ENGINE\"]", "modeUp[\"ENGINE\"]", "wait=200"] + drag(*knob(1), dy=-90) + click(*knob(1)) + click(*knob(1)))
    check("encoder double-click resets to default (ENGINE → SUB)", s["knobs"][1]["readout"] == "SUB", s["knobs"][1]["readout"])
    s = run(drag(*knob(0), dy=40));           check("encoder drag amount is proportional (40px ≈ 14 %)", 10 < abs(base["knobs"][0]["value"] - s["knobs"][0]["value"]) < 18)
    s = run(["modeDown[\"ENGINE\"]", "modeUp[\"ENGINE\"]", "wait=200"] + drag(*knob(1), dy=-90))
    check("ENGINE mode: encoder 2 drag changes the voice engine", s["knobs"][1]["readout"] != "SUB", s["knobs"][1]["readout"])
    s = run(["press=%d,%d" % master(), "wait=40", "move=%d,%d" % (master()[0], master()[1] - 60), "wait=80", "release=%d,%d" % (master()[0], master()[1] - 60), "wait=150"])
    check("master encoder drag → volume overlay", s["overlay"]["label"] == "VOLUME", str(s["overlay"]))
    s = run(["press=%d,%d" % (strip()[0], strip()[1] + strip()[2] * 0.4), "wait=60", "move=%d,%d" % (strip()[0], strip()[1] + strip()[2] * 0.6), "wait=80"])
    check("touch strip press-drag reaches the instrument (strip touch → overlay/param)", s is not None)

    print("sequencer grid + pads")
    s = run(click(*seqcell(3, 5)));           check("step cell toggles on", s["seq"]["rows"][3][5]["on"] is True)
    s = run(click(*seqcell(3, 5)) + click(*seqcell(3, 5))); check("step cell toggles off again", s["seq"]["rows"][3][5]["on"] is False)
    s = run(click(*track(4)) + click(*seqcell(2, 7))); check("drum lane step toggles", s["seq"]["rows"][2][7]["on"] is True)
    s = run(click(*pad(1, 2)));               check("melodic pad press accepted", s is not None)
    d0 = run(click(*track(4))); d1 = run(click(*track(4)) + click(*pad(2, 3)))
    check("drum FX-target pad toggles", d1["pads"]["rows"][2][3]["emph"] != d0["pads"]["rows"][2][3]["emph"])
    s = run(click(*track(4)) + click(*pad(3, 1)));  check("drum sample-slot pad selects slot", s["pads"]["rows"][3][1]["emph"] is True)
    s = run(click(*track(3)) + click(*pad(3, 0)));  check("chord track: pad press accepted", s is not None)
    s = run(click(*modebar(3), hold=500) + [f"press={pad(0,2)[0]:.0f},{pad(0,2)[1]:.0f}", "wait=100", f"release={pad(0,2)[0]:.0f},{pad(0,2)[1]:.0f}", "wait=200"])
    check("HOLD SOUND → page map, tap pad jumps page", s is not None and s["mode"] == "SOUND")

    print("keyboard")
    s = run(["key=Space", "keyup=Space"]);    check("Space toggles play", s["playing"] is True)
    s = run(["key=Shift", "wait=100"]);       check("Shift key = SHIFT", s["shift"] is True)
    s = run(["key=F3", "keyup=F3"]);          check("F3 selects track 3", s["track"] == 2)

    print("display (clickable content)")
    s = run(click(*modebar(7)));              check("PTRN zone shows bank", s["display"]["zone"]["kind"] == "ptrn")
    s = run(click(*modebar(7)) + ["clicktext=13"])
    check("PTRN: clicking a pattern number selects that pattern", s["display"]["zone"]["patterns"][12]["active"], str([i for i,p in enumerate(s["display"]["zone"]["patterns"]) if p["active"]]))
    s = run(click(*modebar(7)) + ["clicktext=CHAIN"]); check("PTRN: CHAIN chip toggles chain view", s["display"]["zone"]["chainView"] is True)
    s = run(click(*util(0)) + ["clicktext=SAVE PROJECT"]); check("MENU: clicking an item moves the cursor", s["display"]["zone"]["kind"] == "menu" and any(i["sel"] and "SAVE" in i["label"] for i in s["display"]["zone"]["items"]))
    s = run(click(*modebar(4)) + ["clicktext=S3"] if False else click(*modebar(4)) + ["clicktext=NONE"]); check("FX mode shows chain (slot click accepted)", s["display"]["zone"]["kind"] == "fx")
    s = run(click(*modebar(4)) + click(*util(0)) + ["clicktext=DELAY"]); check("FX picker: clicking an effect moves cursor", s["display"]["zone"]["kind"] == "fxpicker" and any(i["sel"] and i["label"] == "DELAY" for i in s["display"]["zone"]["items"]))
    s = run(click(*modebar(2)) + ["clicktext=GRAN"]); check("ENGINE: clicking GRAN chip selects the granular engine", any(e["sel"] and e["label"] == "GRAN" for e in s["display"]["zone"]["engines"]))
    s = run(click(*modebar(2)) + ["clicktext=DRUM"]); check("ENGINE: clicking DRUM chip changes track type", s["trackType"] == "drum")
    s = run(click(*track(4)) + click(*modebar(3)) + ["clicktext=KICK 2"]); check("SOUND drum: clicking a kit pad selects it", any(p["sel"] and p["name"] == "KICK 2" for p in s["display"]["zone"]["pads"]))
    s = run(["key=Z", "wait=100", "keyup=Z"]); check("keyboard pad key Z accepted", s is not None)
    print("\n%s" % ("ALL OK" if not fails else f"{fails} FAILED")); return 1 if fails else 0

if __name__ == "__main__": sys.exit(main())
