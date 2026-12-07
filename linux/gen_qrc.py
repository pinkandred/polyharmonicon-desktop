#!/usr/bin/env python3
"""Regenerates qml.qrc and ui/qmldir from the files present (so adding a component needs no manual listing)."""
import os
root = os.path.dirname(os.path.abspath(__file__))
def qmls(d): return sorted(f for f in os.listdir(os.path.join(root, d)) if f.endswith(".qml"))
lines = ["<RCC>"]
for d in ("classic", "ui"):
    lines.append(f'  <qresource prefix="/{d}">')
    for f in qmls(d): lines.append(f'    <file alias="{f}">{d}/{f}</file>')
    if d == "ui":
        # Physical components stay embedded in the installed instrument, like its QML.
        for sub, exts in (("physical", (".png",)), ("skin", (".png", ".jpg"))):   # skin = the generated studio look (Theme.skin)
            assets = os.path.join(root, d, "assets", sub)
            if os.path.isdir(assets):
                for f in sorted(os.listdir(assets)):
                    if f.endswith(exts):
                        lines.append(f'    <file alias="assets/{sub}/{f}">{d}/assets/{sub}/{f}</file>')
    lines.append(f'    <file alias="qmldir">{d}/qmldir</file>')
    lines.append("  </qresource>")
lines.append("</RCC>")
open(os.path.join(root, "qml.qrc"), "w").write("\n".join(lines) + "\n")
SINGLETONS = ("Theme", "SeqView")        # Theme = design tokens, SeqView = the desktop sequencer's viewport (16 / 32 / 64 steps)
q = [f"singleton {n} 1.0 {n}.qml" for n in SINGLETONS]
for f in qmls("ui"):
    n = f[:-4]
    if n not in SINGLETONS and n != "Main": q.append(f"{n} 1.0 {f}")
open(os.path.join(root, "ui", "qmldir"), "w").write("\n".join(q) + "\n")
