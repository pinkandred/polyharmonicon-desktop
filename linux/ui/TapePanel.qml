import QtQuick
import QtQuick.Shapes

// SR-1 physical representation only. All controls still call the existing tape actions.
Item {
    id: tp
    property var st
    property var dk: st.desk
    property var tape: dk.tape
    property var meters: []
    readonly property real lvL: meters.length > 8 ? meters[8] : 0
    readonly property real lvR: meters.length > 9 ? meters[9] : 0
    readonly property real elapsed: meters.length > 10 ? meters[10] : 0
    signal call(string name, var args)
    readonly property bool spinning: tape.on || tape.rec
    readonly property real ips: tape.speed === 30 ? 2 : 1
    readonly property real seam: 4 * Theme.u

    // The supplied machine's five assembled panels, within the existing SR-1 footprint.
    Plate {
        id: head
        width: parent.width; height: parent.height * 0.185; radius: 6 * Theme.u; screws: true
        Column { anchors.centerIn: parent; spacing: 4 * Theme.u
            Logo { anchors.horizontalCenter: parent.horizontalCenter; size: 42 * Theme.u }
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "POLYHARMONICON"; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.6 * Theme.u }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 178 * Theme.u; height: 32 * Theme.u; radius: 4 * Theme.u
                color: Theme.petrolDeep; border.color: Theme.brassLo
                Text { anchors.centerIn: parent; text: tape.rec ? "● REC  " + Math.floor(tp.elapsed / 60) + ":" + ("0" + Math.floor(tp.elapsed % 60)).slice(-2) : (tape.on ? "TAPE ON" : "BYPASS") + "  ·  " + tape.speed + " IPS"
                    color: tape.rec ? Theme.coral : tape.on ? Theme.lcd : Theme.screenDim
                    font.family: Theme.mono; font.bold: true; font.pixelSize: 13 * Theme.u
                }
            }
        }
    }
    // ---------------------------------------------------------------- deck (authoritative bounds: 35 % of the panel)
    // Layers, back to front, all inside the deck's own rectangle: a tiled petrol-green surface with its brass frame and fixed screws,
    // the cream struts, the tape path, the two reels (independent turning sprites), the lens and its screws, the head assembly with its
    // rollers, and the SR-1 plate. Every piece is a separate clean cut-out of the supplied reference, placed in reference coordinates
    // (503 px wide) scaled by `k` to the deck width. Nothing is stretched: reference space is 575 px tall, and any extra height the deck
    // has beyond that is a margin above the reels plus a longer tape run between reels and head (`dy`).
    Item {
        id: deck
        objectName: "sr1Deck"
        y: head.height + tp.seam; width: parent.width; height: parent.height * 0.35; clip: true
        readonly property real k: width / 503
        readonly property real extra: Math.max(0, height / k - 575)            // reference px of spare height
        readonly property real pad: extra * 0.25                              // margin above the reels
        readonly property real dy: extra * 0.75                               // reels → head: the tape run grows by this
        // Supplied reel sprites include a transparent rim margin; keep their physical discs separated.
        readonly property real reelD: width * 0.531
        readonly property real cxL: width * 0.24
        readonly property real cxR: width * 0.76
        function rx(x) { return (x - 262) * k }                                // reference x → deck x
        function ry(y) { return (y - 285 + pad) * k }                          // reference y of the reel group → deck y
        function by(y) { return (y - 285 + pad + dy) * k }                     // reference y of the head group → deck y
        // surface
        Image { anchors.fill: parent; source: "assets/physical/tm-green-tile.png"; fillMode: Image.Tile; smooth: false }
        Rectangle { anchors.fill: parent; gradient: Gradient { GradientStop { position: 0; color: "#38020A07" } GradientStop { position: 0.35; color: "#00020A07" } GradientStop { position: 1; color: "#44020A07" } } }
        Rectangle { anchors.fill: parent; color: "transparent"; border.color: "#8E7B4B"; border.width: 1.5 * Theme.u }
        Rectangle { anchors.fill: parent; anchors.margins: 1.5 * Theme.u; color: "transparent"; border.color: "#46705D"; border.width: Theme.u * 0.7 }
        Repeater { model: [[327, 312], [697, 312]]
            Screw { size: 9 * Theme.u; turn: index + 0.6; x: deck.rx(modelData[0]) - width / 2; y: deck.ry(modelData[1]) - height / 2 } }
        Screw { size: 9 * Theme.u; turn: 2.2; x: deck.rx(512) - width / 2; y: deck.ry(376) - height / 2 }
        // struts (they stand on the deck floor, so they hang from the bottom edge)
        Image { source: "assets/physical/tm-strut-L.png"; x: deck.rx(262); y: deck.height - 292 * deck.k - 8 * deck.k; width: 72 * deck.k; height: 292 * deck.k; mipmap: true }
        Image { source: "assets/physical/tm-strut-R.png"; x: deck.rx(692); y: deck.height - 292 * deck.k - 8 * deck.k; width: 74 * deck.k; height: 292 * deck.k; mipmap: true }
        // Tensioned tape follows the outer common tangent of each reel and guide roller.
        // The straight cross-deck run is occluded by the existing head and roller cut-outs.
        Item {
            id: tapeCv
            objectName: "sr1TapePath"
            anchors.fill: parent
            function tangent(left) {
                var cx = left ? deck.cxL : deck.cxR, cy = deck.ry(464.5)
                var gx = deck.rx(left ? 339.5 : 686), gy = deck.by(674)
                var rr = deck.reelD * 0.37, gr = 30 * deck.k
                var dx = gx - cx, dy = gy - cy, d = Math.sqrt(dx * dx + dy * dy)
                var ux = dx / d, uy = dy / d, q = (rr - gr) / d
                var side = left ? 1 : -1, t = Math.sqrt(1 - q * q)
                var nx = ux * q - side * uy * t, ny = uy * q + side * ux * t
                return [cx + rr * nx, cy + rr * ny, gx + gr * nx, gy + gr * ny]
            }
            readonly property var leftRun: tangent(true)
            readonly property var rightRun: tangent(false)
            readonly property var headRun: [deck.rx(339.5), deck.by(674) + 30 * deck.k,
                                            deck.rx(686), deck.by(674) + 30 * deck.k]
            Repeater {
                model: [tapeCv.leftRun, tapeCv.rightRun]
                Shape {
                    id: wrap
                    readonly property real radius: 30 * deck.k
                    readonly property real gx: deck.rx(index === 0 ? 339.5 : 686)
                    readonly property real gy: deck.by(674)
                    x: gx - radius; y: gy - radius; width: 2 * radius; height: width
                    antialiasing: true
                    ShapePath {
                        strokeColor: "#38271A"; strokeWidth: 9 * deck.k; fillColor: "transparent"
                        capStyle: ShapePath.FlatCap
                        startX: modelData[2] - wrap.gx + wrap.radius
                        startY: modelData[3] - wrap.gy + wrap.radius
                        PathArc { x: wrap.radius; y: 2 * wrap.radius; radiusX: wrap.radius; radiusY: radiusX
                            direction: index === 0 ? PathArc.Counterclockwise : PathArc.Clockwise }
                    }
                }
            }
            Repeater {
                model: [tapeCv.leftRun, tapeCv.rightRun, tapeCv.headRun]
                Item {
                    objectName: ["sr1TapeL", "sr1TapeR", "sr1TapeHead"][index]
                    x: modelData[0]; y: modelData[1]
                    width: Math.hypot(modelData[2] - modelData[0], modelData[3] - modelData[1])
                    height: 9 * deck.k
                    transformOrigin: Item.TopLeft
                    rotation: Math.atan2(modelData[3] - modelData[1], modelData[2] - modelData[0]) * 180 / Math.PI
                    Rectangle { x: deck.k; y: -parent.height / 2 + 2 * deck.k; width: parent.width; height: parent.height + deck.k; color: "#600A0905"; antialiasing: true }
                    Image { objectName: "sr1TapeMaterial"; y: -parent.height / 2; width: parent.width; height: parent.height
                        source: "assets/physical/sr1-supplied-tape.png"; smooth: true }
                    Rectangle { y: -parent.height / 2; width: parent.width; height: 0.6 * deck.k; color: "#887C5537"; antialiasing: true }
                }
            }
        }
        // reels: each its own square sprite, centred on its axis, turning in place
        Reel { id: reelL; objectName: "sr1ReelL"; size: deck.reelD; x: deck.cxL - size / 2; y: deck.ry(464.5) - size / 2
            spinning: tp.spinning; speed: tp.ips; angle: 0; plain: true; source: "assets/physical/sr1-supplied-reel-left.png" }
        Reel { id: reelR; objectName: "sr1ReelR"; size: deck.reelD; x: deck.cxR - size / 2; y: deck.ry(464.5) - size / 2
            spinning: tp.spinning; speed: 0.85 * tp.ips; angle: 0; plain: true; source: "assets/physical/sr1-supplied-reel-right.png" }
        // lens ring and its two screws sit midway between the reels and the head
        Image { source: "assets/physical/tm-lens.png"; width: 60 * deck.k; height: width; x: deck.rx(512) - width / 2; y: deck.ry(585) + deck.dy * deck.k * 0.35 - height / 2; mipmap: true }
        Image { source: "assets/physical/tm-screw-a.png"; width: 32 * deck.k; height: width; x: deck.rx(454.5) - width / 2; y: deck.ry(596.5) + deck.dy * deck.k * 0.35 - height / 2; mipmap: true }
        Image { source: "assets/physical/tm-screw-b.png"; width: 32 * deck.k; height: width; x: deck.rx(569.5) - width / 2; y: deck.ry(596.5) + deck.dy * deck.k * 0.35 - height / 2; mipmap: true }
        // head assembly: soft contact shadow, the mount, the rollers turning with tape speed, then the plate
        Rectangle { x: deck.rx(402); y: deck.by(630); width: 222 * deck.k; height: 112 * deck.k; radius: 8 * deck.k; color: "#52010A06" }
        Image { id: head2; source: "assets/physical/tm-head.png"; x: deck.rx(358); y: deck.by(620); width: 310 * deck.k; height: 122 * deck.k; mipmap: true }
        Repeater { model: 2
            Image { id: roll; source: "assets/physical/tm-roller-" + (index === 0 ? "L" : "R") + ".png"; width: 60 * deck.k; height: width
                x: deck.rx(index === 0 ? 339.5 : 686) - width / 2; y: deck.by(674) - height / 2; mipmap: true
                transformOrigin: Item.Center
                property real a: 0
                rotation: a
                FrameAnimation { running: tp.spinning; onTriggered: roll.a = (roll.a + frameTime * 300 * tp.ips) % 360 } }
        }
        Rectangle { x: deck.rx(352) + 2 * deck.k; y: deck.by(737.5) + 4 * deck.k; width: 321 * deck.k; height: 105 * deck.k; radius: 5 * deck.k; color: "#52010A06" }
        Image { source: "assets/physical/tm-plate.png"; x: deck.rx(350); y: deck.by(735); width: 326 * deck.k; height: 112 * deck.k; mipmap: true }
    }

    Plate {
        id: meterBank
        y: deck.y + deck.height + tp.seam; width: parent.width; height: parent.height * 0.145; radius: 4 * Theme.u
        Row { anchors.fill: parent; anchors.margins: 4 * Theme.u; spacing: 4 * Theme.u
            VuMeter { objectName: "sr1VuL"; width: (meterBank.width - 12 * Theme.u) / 2; height: meterBank.height - 8 * Theme.u; caption: "LEFT"; level: tp.lvL }
            VuMeter { objectName: "sr1VuR"; width: (meterBank.width - 12 * Theme.u) / 2; height: meterBank.height - 8 * Theme.u; caption: "RIGHT"; level: tp.lvR }
        }
    }
    Plate {
        id: tr
        y: meterBank.y + meterBank.height + tp.seam; width: parent.width; height: parent.height * 0.098; radius: 4 * Theme.u
        Row { anchors.centerIn: parent; spacing: 4 * Theme.u
            KeyButton { physical: true; objectName: "tapeRew"; width: 54 * Theme.u; height: tr.height * 0.82; art: Theme.studio ? "assets/skin/tape-rew.png" : "assets/physical/tm-key-rew.png" }
            KeyButton { physical: true; objectName: "tapePlay"; width: 54 * Theme.u; height: tr.height * 0.82; active: tape.on; art: Theme.studio ? "assets/skin/tape-play.png" : "assets/physical/tm-key-play.png"; artLit: Theme.studio ? "assets/skin/tape-play-lit.png" : ""; glowColor: "#35E8DA"; glowAmount: 0.7; onClicked: tp.call("deskTapeTransport", ["play"]) }
            KeyButton { physical: true; objectName: "tapeStop"; width: 54 * Theme.u; height: tr.height * 0.82; art: Theme.studio ? "assets/skin/tape-stop.png" : "assets/physical/tm-key-stop.png"; onClicked: tp.call("deskTapeTransport", ["stop"]) }
            KeyButton { physical: true; objectName: "tapeRec"; width: 54 * Theme.u; height: tr.height * 0.82; active: tape.rec; art: Theme.studio ? "assets/skin/tape-rec.png" : "assets/physical/tm-key-rec.png"; artLit: Theme.studio ? "assets/skin/tape-rec-lit.png" : ""; glowColor: "#FF5A2A"; glowAmount: 0.7; onClicked: tp.call("deskTapeTransport", ["rec"]) }
        }
    }
    Plate {
        id: controls
        y: tr.y + tr.height + tp.seam; width: parent.width; height: parent.height - y; radius: 4 * Theme.u; screws: true
        Rectangle { x: parent.width / 2; y: 5 * Theme.u; width: Theme.u; height: parent.height - 10 * Theme.u; color: "#AA946B"; opacity: 0.6 }
        Item { x: 8 * Theme.u; width: parent.width / 2 - 10 * Theme.u; height: parent.height
            Text { x: 8 * Theme.u; y: 14 * Theme.u; text: "TAPE"; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
            // studio skin: bright teal pilot lamp with a glow that spills onto the panel (lens in a brass bezel)
            Item { id: lamp; visible: Theme.studio; x: 10 * Theme.u; y: 43 * Theme.u; width: 16 * Theme.u; height: width
                property real lit: tape.on ? 1 : 0
                Behavior on lit { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
                Halo { z: -1; width: lamp.width; height: lamp.height; color: "#2EF2D6"; amount: lamp.lit; cornerRadius: width / 2; spread: 28 * Theme.u; peak: 0.55 }
                Rectangle { anchors.fill: parent; radius: width / 2; color: "#2A2113"; border.color: Theme.brass; border.width: 1.6 * Theme.u }
                Rectangle { anchors.fill: parent; anchors.margins: 2.2 * Theme.u; radius: width / 2
                    gradient: Gradient { GradientStop { position: 0; color: Qt.rgba(0.12 + 0.55 * lamp.lit, 0.24 + 0.72 * lamp.lit, 0.24 + 0.66 * lamp.lit, 1) }
                                         GradientStop { position: 1; color: Qt.rgba(0.04 + 0.04 * lamp.lit, 0.11 + 0.62 * lamp.lit, 0.12 + 0.56 * lamp.lit, 1) } } }
                Rectangle { x: 4.6 * Theme.u; y: 3.6 * Theme.u; width: 4 * Theme.u; height: 2.4 * Theme.u; radius: height / 2; color: Qt.rgba(1, 1, 1, 0.35 + 0.5 * lamp.lit) }
            }
            Rectangle { visible: !Theme.studio; x: 10 * Theme.u; y: 43 * Theme.u; width: 16 * Theme.u; height: width; radius: width / 2; color: "#8F682F"; border.color: "#534128"; border.width: Theme.u
                Rectangle { anchors.fill: parent; anchors.margins: 2 * Theme.u; radius: width / 2
                    gradient: Gradient { GradientStop { position: 0; color: tape.on ? "#FFF4AF" : "#805B33" } GradientStop { position: 1; color: tape.on ? "#ED7A27" : "#493119" } }
                }
            }
            Text { x: 34 * Theme.u; y: 45 * Theme.u; text: tape.on ? "ON" : "OFF"; color: Theme.inkSoft; font.family: Theme.narrow; font.bold: true; font.pixelSize: 11 * Theme.u }
            Item { objectName: "tapeSwitch"; x: 6 * Theme.u; y: 69 * Theme.u; width: 58 * Theme.u; height: 44 * Theme.u
                // studio skin: generated brass two-way toggle with a warm-cream cap, strict top-down (assets/skin/tape-switch-*.png): lever left = OFF, right = ON
                // dark engraved slot behind the lever so the cream cap reads against the cream panel
                Rectangle { visible: Theme.studio; x: 0; anchors.verticalCenter: parent.verticalCenter; width: 58 * Theme.u; height: 38 * Theme.u; radius: 19 * Theme.u
                    gradient: Gradient { GradientStop { position: 0; color: "#0A1D1E" } GradientStop { position: 1; color: "#173533" } }
                    border.color: Theme.brassLo; border.width: Theme.u }
                Rectangle { visible: Theme.studio; x: 14 * Theme.u; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: 1.5 * Theme.u; width: 30 * Theme.u; height: width; radius: width / 2; color: "#66000000" }
                Repeater { model: Theme.studio ? 2 : 0
                    Image { x: 1 * Theme.u; anchors.verticalCenter: parent.verticalCenter; width: 56 * Theme.u; height: width * 674 / 1120
                        source: "assets/skin/tape-switch-" + (index === 0 ? "off" : "on") + ".png"; mipmap: true; smooth: true
                        opacity: (index === 1) === tape.on ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 70 } } } }
                Rectangle { visible: !Theme.studio; x: 2 * Theme.u; anchors.verticalCenter: parent.verticalCenter; width: 42 * Theme.u; height: width; radius: width / 2; color: "#182B24"; border.color: "#6C5D3B"; border.width: 2 * Theme.u
                    Rectangle { anchors.centerIn: parent; width: parent.width * 0.72; height: width; radius: width / 2
                        gradient: Gradient { GradientStop { position: 0; color: "#F0E4BC" } GradientStop { position: 1; color: "#A99D78" } }
                        Rectangle { anchors.centerIn: parent; width: 4 * Theme.u; height: 17 * Theme.u; radius: 2 * Theme.u
                            gradient: Gradient { GradientStop { position: 0; color: "#FFFAE0" } GradientStop { position: 1; color: "#847E67" } }
                            rotation: tape.on ? -24 : 24
                            Behavior on rotation { NumberAnimation { duration: 65; easing.type: Easing.OutQuad } }
                        }
                    }
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tp.call("deskTape", [!tape.on]) }
            }
            Text { x: 8 * Theme.u; y: parent.height - 69 * Theme.u; text: "SPEED (IPS)"; color: Theme.ink; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 0.7 * Theme.u }
            Rectangle { x: 5 * Theme.u; y: parent.height - 51 * Theme.u; width: parent.width - 12 * Theme.u; height: 42 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: Theme.brassLo; border.width: Theme.u }
            Row { x: 10 * Theme.u; y: parent.height - 46 * Theme.u; spacing: 4 * Theme.u
                Repeater { model: [15, 30]
                    KeyButton { physical: !Theme.studio; dark: Theme.studio && tape.speed === modelData; inkColor: Theme.studio && tape.speed === modelData ? Theme.brassHi : "transparent"   // studio: brass-bezel keycaps, the chosen speed is the petrol key with brass figures
                        objectName: "tapeSpeed" + modelData; width: 42 * Theme.u; height: 32 * Theme.u; active: !Theme.studio && tape.speed === modelData; tint: Theme.brass; capColor: tape.speed === modelData ? Theme.petrol : Theme.creamLo
                        text: String(modelData); fontSize: 13 * Theme.u; onClicked: tp.call("deskTapeSpeed", [modelData]) }
                }
            }
        }
        Item { x: parent.width / 2 + 4 * Theme.u; width: parent.width / 2 - 14 * Theme.u; height: parent.height
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 14 * Theme.u; text: "DRIVE"; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 32 * Theme.u; text: "RECORD LEVEL"; color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
            Sr1DriveKnob { objectName: "tapeDrive"; x: (parent.width - width) / 2; y: 52 * Theme.u; dial: 60 * Theme.u; value: tape.drive; defaultValue: 0.4
                onMoved: (v) => tp.call("deskTapeDrive", [v]) }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: parent.height - 24 * Theme.u; text: "GAIN"; color: Theme.ink; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1 * Theme.u }
        }
    }
}
