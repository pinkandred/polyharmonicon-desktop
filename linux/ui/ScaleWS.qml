import QtQuick

// SCALE: a harmonic workspace. The key wheel and keyboard show which notes belong to the scale; the scale chooser shows the
// interval shape of each; the chord ladder lists the chords the scale really builds (triads, sevenths, add9) — press one to
// hear it — and related keys are the engine's own suggestions. Nothing here is separate theory: it is what the pads,
// the chord tracks and the sequencer use.
Item {
    id: sw
    property var st
    property var dk: st.desk
    property string uiMode: "SCALE"
    signal call(string name, var args)
    signal select(var s)
    readonly property var hm: dk.harmony
    readonly property real chordW: Math.max(40 * Theme.u, (lad.body.width - 16 * Theme.u - 56 * Theme.u - 34 * Theme.u - 30 * Theme.u - 88 * Theme.u) / 3)
    readonly property real gap: 8 * Theme.u
    Well {
        anchors.fill: parent
        Item {
            id: head
            x: 8 * Theme.u; y: 6 * Theme.u; width: parent.width - 16 * Theme.u; height: 44 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; x: 6 * Theme.u; spacing: 10 * Theme.u
                ModeGlyph { kind: "keys"; size: 26 * Theme.u; ink: Theme.screenInk; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "SCALE"; color: Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "•"; color: Theme.enamelSage; font.pixelSize: 16 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: dk.keyNames[dk.root] + " " + dk.scale.toUpperCase(); color: Theme.creamHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "(" + (sw.hm.scaleIntervals.filter(function (s) { return s.name === dk.scale })[0] || { mode: "" }).mode.toLowerCase() + ")"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 13 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        // ---- left: wheel + keyboard ----
        Card { id: wheelCard; title: "CIRCLE OF FIFTHS"; x: 12 * Theme.u; y: head.y + head.height + 2 * Theme.u; width: parent.width * 0.46; height: parent.height - y - 12 * Theme.u
            ScaleWheel { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: (parent.height - 34 * Theme.u) * 0.72; root: dk.root; tones: dk.scaleTones; keyNames: dk.keyNames
                onPickRoot: (pc) => sw.call("deskScale", [pc, dk.scale]) }
            Rectangle { x: 6 * Theme.u; y: (parent.height - 34 * Theme.u) * 0.74; width: parent.width - 12 * Theme.u; height: (parent.height - 34 * Theme.u) * 0.26; radius: 3 * Theme.u; color: Theme.cream; border.color: Theme.creamEdge; border.width: Theme.u }
            MiniKeys { x: 10 * Theme.u; y: (parent.height - 34 * Theme.u) * 0.78; width: parent.width - 20 * Theme.u; height: (parent.height - 34 * Theme.u) * 0.21
                root: dk.root; tones: dk.scaleTones; keyNames: dk.keyNames
                onDown: (semi) => sw.call("deskAuditionDown", [semi, 0, true]); onUp: sw.call("deskAuditionUp", []) }
        }
        // ---- right ----
        Item {
            id: right
            x: wheelCard.x + wheelCard.width + sw.gap; y: wheelCard.y; width: parent.width - x - 12 * Theme.u; height: wheelCard.height
            Card { id: scales; title: "SCALE MODE"; painted: true; accent: Theme.cream; width: parent.width; height: 130 * Theme.u
                Row { x: 8 * Theme.u; spacing: 6 * Theme.u
                    Repeater { model: sw.hm.scaleIntervals
                        Item { id: chip
                            readonly property var ivs: modelData.intervals
                            readonly property bool cur: dk.scale === modelData.name
                            width: (scales.body.width - 16 * Theme.u - 5 * 6 * Theme.u) / 6; height: scales.body.height - 8 * Theme.u
                            Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: chip.cur ? "#DEC176" : Theme.strip[index % 8]; border.color: chip.cur ? Theme.brassLo : Theme.darker(Theme.strip[index % 8], 0.35); border.width: chip.cur ? 2 * Theme.u : Theme.u }
                            Text { x: 7 * Theme.u; y: 5 * Theme.u; text: modelData.name; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 11 * Theme.u }
                            Text { x: 7 * Theme.u; y: 20 * Theme.u; text: modelData.mode.toLowerCase(); color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                            Row { x: 7 * Theme.u; y: parent.height - 22 * Theme.u; spacing: 1
                                Repeater { model: 12
                                    Rectangle { width: (chip.width - 14 * Theme.u - 11) / 12; height: 12 * Theme.u; radius: 1
                                        color: chip.ivs.indexOf(index) >= 0 ? Theme.petrolDeep : Theme.alpha(Theme.creamHi, 0.56) } } }
                            MouseArea { id: sm; anchors.fill: parent; hoverEnabled: true; onClicked: sw.call("deskScale", [dk.root, modelData.name]) }
                        } }
                }
            }
            Card { id: rel; title: "RELATED KEYS"; painted: true; accent: Theme.cream; y: scales.height + sw.gap; width: parent.width; height: 66 * Theme.u
                Row { x: 8 * Theme.u; spacing: 8 * Theme.u
                    Repeater { model: sw.hm.related
                        KeyButton { width: (rel.body.width - 16 * Theme.u - Math.max(0, sw.hm.related.length - 1) * 8 * Theme.u) / Math.max(1, sw.hm.related.length); height: 28 * Theme.u; physical: !Theme.studio; text: modelData.name; fontSize: 11 * Theme.u; onClicked: sw.call("deskScale", [modelData.root, modelData.scale]) } }
                }
            }
            Card { id: lad; title: "CHORDS OF THE SCALE  ·  press to hear"; painted: true; accent: Theme.cream; y: rel.y + rel.height + sw.gap; width: parent.width; height: parent.height - y
                Column { x: 8 * Theme.u; y: 0; width: parent.width - 16 * Theme.u; spacing: 3 * Theme.u
                    // column captions
                    Row { spacing: 6 * Theme.u; height: 14 * Theme.u
                        Item { width: 56 * Theme.u; height: 1 }
                        Text { width: 34 * Theme.u; text: "FUNC"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                        Text { width: sw.chordW; text: "TRIAD"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                        Text { width: sw.chordW; text: "7TH"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                        Text { width: sw.chordW; text: "ADD9"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                        Text { text: "NOTES"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
                    }
                    Repeater { model: sw.hm.degrees
                        Row { id: row; spacing: 6 * Theme.u
                            readonly property var dg: modelData
                            height: Math.max(24 * Theme.u, (lad.body.height - 24 * Theme.u - 7 * 3 * Theme.u) / 7)
                            Rectangle { width: 56 * Theme.u; height: parent.height; radius: 3 * Theme.u; color: Theme.alpha(Theme.strip[row.dg.deg % 8], 0.30); border.color: Theme.strip[row.dg.deg % 8]; border.width: 1
                                Text { anchors.centerIn: parent; text: row.dg.roman; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 13 * Theme.u } }
                            Rectangle { width: 34 * Theme.u; height: parent.height; radius: 3 * Theme.u; color: "#061A1B"
                                Text { anchors.centerIn: parent; text: row.dg.func === "T" ? "TON" : row.dg.func === "S" ? "SUB" : "DOM"; color: row.dg.func === "D" ? "#E9A07A" : (row.dg.func === "S" ? "#7FC0D8" : "#8FD0B0"); font.family: Theme.mono; font.bold: true; font.pixelSize: 9.5 * Theme.u } }
                            Repeater { model: [["triad", ""], ["seventh", "7th"], ["ninth", "add9"]]
                                KeyButton { width: sw.chordW; height: row.height; dark: true; text: row.dg[modelData[0]]; fontSize: 11.5 * Theme.u
                                    onPressedDown: sw.call("deskChordDown", [row.dg.deg, modelData[1]]); onReleasedUp: sw.call("deskChordUp", [row.dg.deg, modelData[1]]) } }
                            Text { anchors.verticalCenter: parent.verticalCenter; width: 88 * Theme.u; elide: Text.ElideRight; text: row.dg.notes7.join("  "); color: Theme.inkSoft; font.family: Theme.mono; font.pixelSize: 10.5 * Theme.u }
                        } }
                }
            }
        }
    }
}
