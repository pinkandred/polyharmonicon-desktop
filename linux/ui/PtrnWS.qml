import QtQuick
import QtQuick.Controls

// Two stacked electronic displays: the selected pattern's contents and its chain over time.
Item {
    id: pw
    property var st
    property var dk: st.desk
    property string uiMode: "PTRN"
    signal call(string name, var args)
    signal select(var s)
    readonly property var pt: dk.ptrn
    readonly property int cur: dk.activePattern
    readonly property var cardInfo: dk.patterns[cur]
    readonly property real gap: 9 * Theme.u

    Well {
        anchors.fill: parent
        Item { id: head; x: 12 * Theme.u; y: 6 * Theme.u; width: parent.width - 24 * Theme.u; height: 43 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; spacing: 10 * Theme.u
                ModeGlyph { kind: "grid"; size: 26 * Theme.u; ink: Theme.screenInk; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "PATTERN"; color: Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 24 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Rectangle { width: 45 * Theme.u; height: 31 * Theme.u; radius: 3 * Theme.u; color: Theme.pattern[pw.cur]; border.color: Theme.ink; anchors.verticalCenter: parent.verticalCenter
                    Text { anchors.centerIn: parent; text: pw.cur + 1; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 17 * Theme.u } }
            }
        }
        Item { id: upper; x: 12 * Theme.u; y: head.y + head.height + 2 * Theme.u; width: parent.width - 24 * Theme.u; height: (parent.height - y - 18 * Theme.u) * 0.58
            Card { id: map; title: "TRACKS " + (dk.trackPage * 8 + 1) + "–" + (dk.trackPage * 8 + 8) + "   ·   FIRST 16 STEPS"; width: parent.width * 0.70; height: parent.height
                Rectangle { x: 6 * Theme.u; y: 0; width: parent.width - 12 * Theme.u; height: parent.height - 9 * Theme.u; radius: 3 * Theme.u; color: Theme.petrolDeep; border.color: "#285050"; border.width: Theme.u }
                Item { x: 12 * Theme.u; y: 11 * Theme.u; width: parent.width - 24 * Theme.u; height: parent.height - 24 * Theme.u
                    Repeater { model: 8
                        Item { id: trackRow; readonly property int t: dk.trackPage * 8 + index; y: index * parent.height / 8; width: parent.width; height: parent.height / 8
                            Rectangle { x: 0; y: 4 * Theme.u; width: 7 * Theme.u; height: parent.height - 8 * Theme.u; radius: Theme.u; color: Theme.track[t] }
                            Text { x: 12 * Theme.u; width: 74 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: (t + 1) + " " + dk.tracks[t].name; color: st.track === t ? Theme.screenInk : Theme.screenDim; font.family: Theme.sans; font.bold: st.track === t; font.pixelSize: 10 * Theme.u }
                            Row { x: 91 * Theme.u; height: parent.height; spacing: 1.5 * Theme.u
                                Repeater { model: 16
                                    Item { readonly property bool hit: pw.cardInfo.mini[trackRow.t].charAt(index) === "1"
                                        width: (trackRow.width - 92 * Theme.u - 15 * 1.5 * Theme.u) / 16; height: parent.height - 4 * Theme.u; y: 2 * Theme.u
                                        Rectangle { anchors.fill: parent; radius: 2 * Theme.u; color: index % 4 === 0 ? "#103638" : "#0B292B"; border.color: "#173F40"; border.width: Theme.u * 0.7 }
                                        PhosphorTrace { visible: parent.hit; anchors.fill: parent; anchors.margins: Theme.u; velocity: 0.9; ink: Theme.strip[trackRow.t % 8] } } }
                            }
                            MouseArea { anchors.fill: parent; onClicked: pw.call("deskTrack", [trackRow.t]) }
                        } }
                }
            }
            Card { id: ops; accent: Theme.cream; title: "PATTERN OPERATIONS"; x: map.width + pw.gap; width: parent.width - x; height: parent.height * 0.64
                Grid { x: 10 * Theme.u; y: 1 * Theme.u; columns: 2; spacing: 6 * Theme.u
                    Repeater { model: [["COPY", "copy"], ["PASTE", "paste"], ["DUPLICATE", "duplicate"], ["MUTATE", "mutate"], ["UNDO", "undo"], ["CLEAR ALL", "clear"]]
                        KeyButton { width: (ops.width - 26 * Theme.u) / 2; height: 34 * Theme.u; dark: true; text: modelData[0]; fontSize: 10 * Theme.u
                            onClicked: modelData[1] === "clear" ? pw.call("deskPatternClear", []) : pw.call("deskPatternOp", [modelData[1]]) } }
                }
            }
            Card { id: settings; accent: Theme.cream; title: "PATTERN SETTINGS"; x: ops.x; y: ops.height + pw.gap; width: ops.width; height: parent.height - y
                Row { x: 10 * Theme.u; y: 5 * Theme.u; spacing: 5 * Theme.u
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "LENGTH"; color: Theme.screenInk; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u }
                    KeyButton { width: 30 * Theme.u; height: 25 * Theme.u; dark: true; text: "−"; onClicked: pw.call("deskSeqLen", [Math.max(1, dk.seq.len - 1)]) }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: dk.seq.len; color: Theme.lcd; font.family: Theme.mono; font.bold: true; font.pixelSize: 15 * Theme.u }
                    KeyButton { width: 30 * Theme.u; height: 25 * Theme.u; dark: true; text: "+"; onClicked: pw.call("deskSeqLen", [Math.min(64, dk.seq.len + 1)]) }
                }
                Text { x: 10 * Theme.u; y: 39 * Theme.u; text: "SELECTED TRACK  ·  " + dk.tracks[st.track].name; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
            }
        }
        Card { id: chain; x: 12 * Theme.u; y: upper.y + upper.height + pw.gap; width: parent.width - 24 * Theme.u; height: parent.height - y - 12 * Theme.u; title: "CHAIN   ·   THE ORDER PATTERNS PLAY"
            Rectangle { x: 7 * Theme.u; y: 1 * Theme.u; width: parent.width - 14 * Theme.u; height: Math.max(50 * Theme.u, parent.height - 51 * Theme.u); radius: 3 * Theme.u; color: Theme.petrolDeep; border.color: "#2B5552"; border.width: Theme.u }
            Flickable { id: timeline; objectName: "chainViewport"; x: 12 * Theme.u; y: 10 * Theme.u; width: parent.width - 24 * Theme.u; height: Math.max(45 * Theme.u, parent.height - 68 * Theme.u)
                clip: true; contentWidth: Math.max(width, entries.implicitWidth + 20 * Theme.u); contentHeight: height; boundsBehavior: Flickable.StopAtBounds; acceptedButtons: Qt.LeftButton
                ScrollBar.horizontal: InstrumentScrollBar { objectName: "chainScroll" }
                Row { y: timeline.height * 0.28; spacing: 2 * Theme.u; z: -1
                    Repeater { model: Math.max(0, Math.ceil(timeline.width / (74 * Theme.u)))
                        Rectangle { width: 72 * Theme.u; height: Math.max(37 * Theme.u, timeline.height * 0.54); radius: 3 * Theme.u; color: "#07201F"; border.color: "#12393A"; border.width: Theme.u } } }
                Row { id: entries; y: timeline.height * 0.28; spacing: 2 * Theme.u
                    Repeater { model: pw.pt.chain.length
                        Item { objectName: "chainEntry" + index; width: 72 * Theme.u; height: Math.max(37 * Theme.u, timeline.height * 0.54)
                            readonly property int pattern: pw.pt.chain[index]
                            readonly property bool playing: pw.pt.playingIndex === index
                            readonly property bool cursor: pw.pt.cursor === index
                            Text { x: 2 * Theme.u; y: -14 * Theme.u; text: index * 4 + 1; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: 9 * Theme.u }
                            Rectangle { anchors.fill: parent; radius: 3 * Theme.u; color: "#05191B"; border.color: playing ? Theme.creamHi : (cursor ? Theme.brassHi : "#173F40"); border.width: playing || cursor ? 2 * Theme.u : Theme.u }
                            PhosphorTrace { anchors.fill: parent; anchors.margins: 2 * Theme.u; velocity: playing ? 1 : 0.8; ink: Theme.pattern[pattern] }
                            Text { anchors.centerIn: parent; text: (pattern + 1 < 10 ? "0" : "") + (pattern + 1); color: "#14231F"; font.family: Theme.sans; font.bold: true; font.pixelSize: 20 * Theme.u }
                            Rectangle { visible: playing || cursor; x: 0; y: -11 * Theme.u; width: 2 * Theme.u; height: parent.height + 18 * Theme.u; color: playing ? Theme.creamHi : Theme.brassHi }
                            MouseArea { anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: (m) => { if (m.button === Qt.RightButton) pw.call("deskChain", ["delete", index]); else { pw.call("deskChain", ["cursor", index]); pw.call("deskPattern", [pattern]) } } }
                        } }
                }
                Text { visible: pw.pt.chain.length === 0; anchors.centerIn: parent; text: "NO CHAIN  ·  THE SELECTED PATTERN LOOPS"; y: -6 * Theme.u; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 12 * Theme.u; font.letterSpacing: 1 * Theme.u }
            }
            Row { x: 8 * Theme.u; y: parent.height - 39 * Theme.u; spacing: 7 * Theme.u
                KeyButton { objectName: "chainQueue"; width: 90 * Theme.u; height: 28 * Theme.u; dark: !pw.pt.queue; active: pw.pt.queue; tint: Theme.recRed; text: pw.pt.queue ? "● REC CHAIN" : "REC CHAIN"; fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["queue"]) }
                KeyButton { objectName: "chainAdd"; width: 83 * Theme.u; height: 28 * Theme.u; dark: true; text: "+ ADD " + (pw.cur + 1); fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["append", pw.cur]) }
                KeyButton { width: 74 * Theme.u; height: 28 * Theme.u; dark: true; text: "REMOVE"; fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["delete", pw.pt.cursor]) }
                KeyButton { width: 70 * Theme.u; height: 28 * Theme.u; dark: true; text: "CLEAR"; fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["clear"]) }
                KeyButton { width: 104 * Theme.u; height: 28 * Theme.u; dark: true; text: "KEEP LOOP"; fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["capture"]) }
                KeyButton { width: 130 * Theme.u; height: 28 * Theme.u; dark: !pw.pt.bouncing; active: pw.pt.bouncing; tint: Theme.brass; text: pw.pt.bouncing ? "BOUNCING " + Math.round(pw.pt.bounce * 100) + "%" : "BOUNCE TO WAV"; fontSize: 9 * Theme.u; onClicked: pw.call("deskChain", ["bounce"]) }
            }
        }
    }
}
