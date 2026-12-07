import QtQuick
import QtQuick.Controls

// Nine-position modulation rack. The six equipped sources are the real synth/FX LFOs;
// vacant bays stay visibly vacant until a source has a DSP and persistence path.
Item {
    id: mw
    property var st
    property var dk: st.desk
    property string uiMode: "MOD"
    signal call(string name, var args)
    signal select(var s)
    readonly property var sources: dk.mod || []
    readonly property var paints: ["#E8A29F", "#9BC7E0", "#ABD3B4", "#E8CD88", "#C5A9D9", "#9BCDE2", "#BAD4B4", "#F0B58B", "#E4A2B5"]
    readonly property real gap: 8 * Theme.u
    function paint(i) { return paints[i % 9] }
    Well {
        anchors.fill: parent
        Item { id: head; x: 12 * Theme.u; y: 4 * Theme.u; width: parent.width - 24 * Theme.u; height: 30 * Theme.u
            Text { anchors.verticalCenter: parent.verticalCenter; text: "MOD"; color: Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 22 * Theme.u; font.letterSpacing: 1 * Theme.u }
            KeyButton { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; width: 128 * Theme.u; height: 24 * Theme.u; dark: true; text: "ARP / LIBRARY"; fontSize: 9 * Theme.u; onClicked: extras.open() }
        }
        Grid { id: rack; x: 11 * Theme.u; y: head.y + head.height + 2 * Theme.u; width: parent.width - 22 * Theme.u; height: parent.height - y - 11 * Theme.u; columns: 3; rows: 3; spacing: mw.gap
            Repeater { model: 9
                Card { id: module; objectName: "modModule" + index; painted: true; accent: mw.paint(index); title: ""
                    width: (rack.width - 2 * mw.gap) / 3; height: (rack.height - 2 * mw.gap) / 3
                    readonly property var src: mw.sources[index] || ({ available: false, type: "EMPTY", knobs: [], target: "", wave: 0, bank: "", idx: 0, page: 0, armed: false })
                    readonly property bool equipped: src.available === true
                    readonly property bool on: src.on !== false
                    Rectangle { x: 8 * Theme.u; y: -17 * Theme.u; width: 28 * Theme.u; height: 26 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: Theme.brassLo
                        Text { anchors.centerIn: parent; text: index + 1; color: Theme.creamHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u } }
                    Choice { visible: module.equipped; x: 43 * Theme.u; y: -17 * Theme.u; width: parent.width - 90 * Theme.u; height: 25 * Theme.u
                        model: ["LFO", "RANDOM"]; current: module.src.wave === 4 ? 1 : 0; fontSize: 11 * Theme.u
                        onPicked: (i) => mw.call("deskKnob", [module.src.bank === "fx" ? "FX" : "SOUND", module.src.page, 2, i === 1 ? 100 : 0]) }
                    Text { visible: !module.equipped; x: 44 * Theme.u; y: -14 * Theme.u; text: "UNASSIGNED"; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
                    PowerLamp { objectName: "modPower" + index; visible: module.equipped; x: parent.width - 37 * Theme.u; y: -15 * Theme.u; size: 20 * Theme.u; on: module.src.on !== false
                        onClicked: mw.call("deskLfoPower", [module.src.bank, module.src.idx]) }
                    Rectangle { x: 7 * Theme.u; y: 13 * Theme.u; width: parent.width * 0.57; height: parent.height * 0.34; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: Theme.darker(module.accent, 0.35); border.width: Theme.u
                        Canvas { id: scope; opacity: module.on ? 1 : 0.35; anchors.fill: parent; anchors.margins: 3 * Theme.u; visible: module.equipped
                            property real wave: module.src.wave
                            property real depth: module.src.knobs.length > 1 ? module.src.knobs[1].value : 0
                            onWaveChanged: requestPaint(); onDepthChanged: requestPaint(); onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
                            property real rate: module.src.knobs.length > 0 ? module.src.knobs[0].value : 50
                            property color ink: module.accent
                            onRateChanged: requestPaint()
                            onPaint: {
                                var g = getContext("2d"); g.reset(); g.clearRect(0, 0, width, height)
                                // instrument graticule
                                g.strokeStyle = "rgba(140,190,175,0.13)"; g.lineWidth = 1
                                for (var gx = 1; gx < 8; gx++) { g.beginPath(); g.moveTo(width * gx / 8, 0); g.lineTo(width * gx / 8, height); g.stroke() }
                                for (var gy = 1; gy < 4; gy++) { g.beginPath(); g.moveTo(0, height * gy / 4); g.lineTo(width, height * gy / 4); g.stroke() }
                                g.strokeStyle = "rgba(140,190,175,0.30)"; g.beginPath(); g.moveTo(0, height / 2); g.lineTo(width, height / 2); g.stroke()
                                var live = depth > 0.5
                                var amp = height * (0.22 + 0.24 * depth / 100), cyc = 1 + rate / 100 * 2.6, ph = (index * 0.37) % 1
                                function wv(x) {
                                    var t = x / width * cyc + ph, p = t - Math.floor(t), st = Math.floor(t * 4)
                                    var rnd = Math.sin((st + 1 + index * 3) * 127.1) * 43758.5453
                                    return wave === 1 ? 1 - 4 * Math.abs(p - .5) : wave === 2 ? 2 * p - 1 : wave === 3 ? (p < .5 ? 1 : -1) : wave === 4 ? 2 * (rnd - Math.floor(rnd)) - 1 : Math.sin(t * 6.28318)
                                }
                                // glow pass then core pass
                                var passes = [[9, 0.10], [5, 0.20], [2.6, live ? 0.95 : 0.5], [1.1, live ? 1 : 0.65]]
                                for (var pi = 0; pi < passes.length; pi++) {
                                    g.strokeStyle = Qt.rgba(ink.r, ink.g, ink.b, passes[pi][1]); g.lineWidth = passes[pi][0] * Theme.u * 0.7; g.lineJoin = "round"
                                    g.beginPath()
                                    var prev = 0
                                    for (var x = 0; x <= width; x += 2) { var v = wv(x), y = height / 2 - v * amp; if (x === 0) g.moveTo(x, y); else { if (wave === 3 || wave === 4) g.lineTo(x, prev); g.lineTo(x, y) } prev = y }
                                    g.stroke()
                                }
                            }
                        }
                        Text { visible: !module.equipped; anchors.centerIn: parent; text: "NO SOURCE"; color: Theme.screenFaint; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                    }
                    Rectangle { x: parent.width * 0.60; y: 13 * Theme.u; width: parent.width * 0.37 - 7 * Theme.u; height: parent.height * 0.68; radius: 3 * Theme.u; color: Theme.petrolDeep; border.color: Theme.darker(module.accent, 0.35); border.width: Theme.u
                        Text { x: 6 * Theme.u; y: 5 * Theme.u; text: "TARGET"; color: Theme.screenDim; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u }
                        Rectangle { visible: module.equipped; x: 5 * Theme.u; y: 22 * Theme.u; width: parent.width - 10 * Theme.u; height: 34 * Theme.u; radius: 2 * Theme.u
                            color: module.src.target ? Theme.alpha(module.accent, 0.16) : "transparent"; border.color: Theme.alpha(module.accent, module.src.target ? 0.6 : 0.2); border.width: Theme.u
                            Text { x: 5 * Theme.u; y: 3 * Theme.u; width: parent.width - 10 * Theme.u; elide: Text.ElideRight; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 0.5 * Theme.u
                                text: module.src.target ? module.src.target.replace(/-/g, " ").toUpperCase() : "NOT MAPPED"; color: module.src.target ? Theme.screenInk : Theme.screenFaint }
                            Text { x: 5 * Theme.u; y: 18 * Theme.u; width: parent.width - 10 * Theme.u; elide: Text.ElideRight; font.family: Theme.mono; font.bold: true; font.pixelSize: 10.5 * Theme.u
                                text: module.src.target ? "AMT " + (module.src.knobs.length > 1 ? module.src.knobs[1].readout : "") : "ARM, TOUCH A KNOB"; color: module.src.target ? module.accent : Theme.screenFaint }
                        }
                        Text { visible: !module.equipped; x: 6 * Theme.u; y: 24 * Theme.u; text: "—"; color: Theme.screenFaint; font.family: Theme.mono; font.pixelSize: 9 * Theme.u }
                        KeyButton { visible: module.equipped; anchors.bottom: parent.bottom; anchors.bottomMargin: 6 * Theme.u; anchors.horizontalCenter: parent.horizontalCenter; width: parent.width - 12 * Theme.u; height: 25 * Theme.u
                            dark: !module.src.armed; active: module.src.armed; tint: "#87CBAE"; text: module.src.armed ? "ARMED" : "MAP"; fontSize: 10 * Theme.u
                            onClicked: mw.call("deskMap", [st.track, module.src.idx, module.src.bank]) }
                    }
                    Row { visible: module.equipped; opacity: module.on ? 1 : 0.4; x: 4 * Theme.u; y: parent.height * 0.43; spacing: 0
                        Repeater { model: 4
                            ParamKnob { width: (module.width * 0.58 - 8 * Theme.u) / 4; dial: 34 * Theme.u; lightFace: true; tint: module.accent; armed: module.src.armed
                                k: module.src.knobs.length > index ? module.src.knobs[index] : ({ name: "", readout: "", value: 0, unused: true })
                                mode: module.src.bank === "fx" ? "FX" : "SOUND"; page: module.src.page; slot: index
                                onCall: (n, a) => mw.call(n, a) }
                        }
                    }
                    Text { visible: !module.equipped; x: 10 * Theme.u; y: parent.height * 0.54; width: parent.width * 0.5; wrapMode: Text.WordWrap; text: "Source position available"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
                }
            }
        }
    }
    Popup { id: extras; parent: Overlay.overlay; width: Math.min(780 * Theme.u, Overlay.overlay.width - 30 * Theme.u); height: Math.min(540 * Theme.u, Overlay.overlay.height - 40 * Theme.u)
        x: (Overlay.overlay.width - width) / 2; y: (Overlay.overlay.height - height) / 2; padding: 8 * Theme.u; closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle { color: Theme.cream; radius: 6 * Theme.u; border.color: Theme.brassLo; border.width: 2 * Theme.u }
        contentItem: Item { SoundWS { anchors.fill: parent; st: mw.st; onCall: (n, a) => mw.call(n, a) } }
    }
}
