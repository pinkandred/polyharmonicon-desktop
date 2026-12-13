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


    Plate {
        id: head
        width: parent.width; height: parent.height * 0.185; radius: 6 * Theme.u; screws: true
        // Eight stars mark pairs of sixteenths. Only the moving highlight changes.
        Item {
            id: sky
            visible: Theme.night; width: parent.width-30*Theme.u; height: 43*Theme.u
            anchors.horizontalCenter: parent.horizontalCenter; y: 6*Theme.u
            readonly property var pathY: [0.63,0.3,0.54,0.82,0.31,0.47,0.17,0.69]
            readonly property int cursor: visible && tp.st.playing && tp.dk.seq.playCol >= 0 ? Math.floor(tp.dk.seq.playCol/2)%8 : -1
            Repeater {
                model: sky.visible ? 8 : 0
                Item {
                    x: index*sky.width/7; y: sky.pathY[index]*sky.height
                    readonly property bool lit: index === sky.cursor
                    Rectangle {
                        visible: index < 7; transformOrigin: Item.Left
                        readonly property real dy: ((sky.pathY[index+1] || 0)-sky.pathY[index])*sky.height
                        width: Math.hypot(sky.width/7,dy); height: Math.max(1,Theme.u)
                        rotation: Math.atan2(dy,sky.width/7)*180/Math.PI; color: "#809AB6"
                    }
                    Rectangle { anchors.centerIn: parent; width: parent.lit ? 14*Theme.u : (index%3===0 ? 8 : 5)*Theme.u
                        height: width; radius: width/2; color: parent.lit ? Theme.lcd : Theme.amber
                        Behavior on width { NumberAnimation { duration: 70 } }
                    }
                }
            }
        }
        Row {
            visible: !Theme.night
            anchors.horizontalCenter: parent.horizontalCenter; y: 10*Theme.u; spacing: 4*Theme.u
            Repeater { model: 25
                Rectangle { width: 4*Theme.u; height: 36*Theme.u; radius: width/2; color: "#EFE9FF"
                    Rectangle { width: parent.width; height: parent.height-1.5*Theme.u; radius: width/2; color: Theme.inkSoft }
                }
            }
        }
        Text { x: 12*Theme.u; y: 58*Theme.u; text: "SR–1"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 29*Theme.u; font.letterSpacing: -Theme.u }
        Text { anchors.right: parent.right; anchors.rightMargin: 12*Theme.u; y: 70*Theme.u; text: "STEREO TAPE"; color: Theme.panelPrint; font.family: Theme.mono; font.pixelSize: 13*Theme.u; font.letterSpacing: 1.5*Theme.u }
        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter; y: 100*Theme.u; width: head.width-18*Theme.u; height: 38*Theme.u
            radius: 6*Theme.u; color: Theme.petrolDeep
            Text { anchors.centerIn: parent; text: tape.rec ? "● REC  " + Math.floor(tp.elapsed/60) + ":" + ("0"+Math.floor(tp.elapsed%60)).slice(-2) : (tape.on ? "TAPE ON" : "BYPASS") + "   /   " + tape.speed + " IPS"
                color: tape.rec ? Theme.coral : tape.on ? Theme.lcd : Theme.screenDim
                font.family: Theme.mono; font.bold: true; font.pixelSize: 14*Theme.u }
        }
    }
    // ---------------------------------------------------------------- deck (authoritative bounds: 35 % of the panel)



    // Reference geometry (503 px wide) scaled by `k` to the deck width. Nothing is stretched: reference space is 575 px tall, and any extra height the deck
    // has beyond that is a margin above the reels plus a longer tape run between reels and head (`dy`).
    Item {
        id: deck
        objectName: "sr1Deck"
        y: head.height + tp.seam; width: parent.width; height: parent.height * 0.35; clip: true
        readonly property real k: width / 503
        readonly property real extra: Math.max(0, height / k - 575)            // reference px of spare height
        readonly property real pad: extra * 0.25                              // margin above the reels
        readonly property real dy: extra * 0.75                               // reels → head: the tape run grows by this
        // Leave clearance for each flange and its shadow.
        readonly property real reelD: width * 0.531
        readonly property real cxL: width * 0.24
        readonly property real cxR: width * 0.76
        function rx(x) { return (x - 262) * k }                                // reference x → deck x
        function ry(y) { return (y - 285 + pad) * k }                          // reference y of the reel group → deck y
        function by(y) { return (y - 285 + pad + dy) * k }                     // reference y of the head group → deck y
        Rectangle {
            anchors.fill: parent; radius: 14*Theme.u
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.petrolDeep }
                GradientStop { position: 0.06; color: Theme.petrolHi }
                GradientStop { position: 1; color: Theme.petrolLo }
            }
            border.color: "#171222"; border.width: 2*Theme.u
        }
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
            spinning: tp.spinning; speed: tp.ips; angle: 0 }
        Reel { id: reelR; objectName: "sr1ReelR"; size: deck.reelD; x: deck.cxR - size / 2; y: deck.ry(464.5) - size / 2
            spinning: tp.spinning; speed: 0.85 * tp.ips; angle: 0 }
        Rectangle {
            x: deck.rx(362); y: deck.by(615); width: 302*deck.k; height: 123*deck.k
            radius: 10*deck.k; color: Theme.petrolDeep; border.color: "#635B76"
            Row { anchors.centerIn: parent; spacing: 5*Theme.u
                Repeater { model: 13
                    Rectangle { width: 3*Theme.u; height: (index%3===0 ? 21 : 11)*Theme.u; anchors.verticalCenter: parent.verticalCenter
                        radius: width/2; color: tp.spinning ? Theme.lcd : Theme.screenFaint }
                }
            }
        }
        Repeater { model: 2
            Image { id: roll; source: "assets/physical/tm-roller-" + (index === 0 ? "L" : "R") + ".png"; width: 60 * deck.k; height: width
                x: deck.rx(index === 0 ? 339.5 : 686) - width / 2; y: deck.by(674) - height / 2; mipmap: true
                transformOrigin: Item.Center
                property real a: 0
                rotation: a
                FrameAnimation { running: tp.spinning; onTriggered: roll.a = (roll.a + frameTime * 300 * tp.ips) % 360 } }
        }
        Text { anchors.horizontalCenter: parent.horizontalCenter; y: deck.by(776); text: "2″   /   STEREO"; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: 11*Theme.u; font.letterSpacing: 2*Theme.u }
    }

    Plate {
        id: meterBank
        Rectangle { anchors.fill: parent; color: Theme.petrolDeep; radius: 10*Theme.u }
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
            KeyButton { objectName: "tapeRew"; width: 54*Theme.u; height: 46*Theme.u; symbol: "rewind"; fontSize: 13*Theme.u;  }
            KeyButton { objectName: "tapePlay"; width: 54*Theme.u; height: 46*Theme.u; symbol: "play"; fontSize: 19*Theme.u; active: tape.on; onClicked: tp.call("deskTapeTransport", ["play"]) }
            KeyButton { objectName: "tapeStop"; width: 54*Theme.u; height: 46*Theme.u; symbol: "stop"; fontSize: 19*Theme.u; onClicked: tp.call("deskTapeTransport", ["stop"]) }
            KeyButton { objectName: "tapeRec"; width: 54*Theme.u; height: 46*Theme.u; symbol: "record"; fontSize: 19*Theme.u; active: tape.rec; inkColor: "#BB2453"; onClicked: tp.call("deskTapeTransport", ["rec"]) }
        }
    }
    Plate {
        id: controls
        inset: true
        y: tr.y + tr.height + tp.seam; width: parent.width; height: parent.height - y; radius: 12 * Theme.u; screws: true
        Rectangle { x: parent.width / 2; y: 5 * Theme.u; width: Theme.u; height: parent.height - 10 * Theme.u; color: "#7D7292"; opacity: 0.6 }
        Item { x: 8 * Theme.u; width: parent.width / 2 - 10 * Theme.u; height: parent.height
            Text { x: 8 * Theme.u; y: 14 * Theme.u; text: "TAPE"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u; font.letterSpacing: 1.2 * Theme.u }

            Item { id: lamp; visible: Theme.studio; x: 10 * Theme.u; y: 43 * Theme.u; width: 16 * Theme.u; height: width
                property real lit: tape.on ? 1 : 0
                Behavior on lit { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
                Halo { z: -1; width: lamp.width; height: lamp.height; color: Theme.amber; amount: lamp.lit; cornerRadius: width / 2; spread: 28 * Theme.u; peak: 0.55 }
                Rectangle { anchors.fill: parent; radius: width / 2; color: "#2A2113"; border.color: Theme.brass; border.width: 1.6 * Theme.u }
                Rectangle { anchors.fill: parent; anchors.margins: 2.2 * Theme.u; radius: width / 2
                    gradient: Gradient { GradientStop { position: 0; color: Theme.mix("#302841", Theme.lighter(Theme.amber,0.4), lamp.lit) }
                                         GradientStop { position: 1; color: Theme.mix("#201932", Theme.darker(Theme.amber,0.12), lamp.lit) } } }
                Rectangle { x: 4.6 * Theme.u; y: 3.6 * Theme.u; width: 4 * Theme.u; height: 2.4 * Theme.u; radius: height / 2; color: Qt.rgba(1, 1, 1, 0.35 + 0.5 * lamp.lit) }
            }
            Rectangle { visible: !Theme.studio; x: 10 * Theme.u; y: 43 * Theme.u; width: 16 * Theme.u; height: width; radius: width / 2; color: "#8F682F"; border.color: "#534128"; border.width: Theme.u
                Rectangle { anchors.fill: parent; anchors.margins: 2 * Theme.u; radius: width / 2
                    gradient: Gradient { GradientStop { position: 0; color: tape.on ? "#FFF4AF" : "#805B33" } GradientStop { position: 1; color: tape.on ? "#ED7A27" : "#493119" } }
                }
            }
            Text { x: 34 * Theme.u; y: 45 * Theme.u; text: tape.on ? "ON" : "OFF"; color: Theme.panelDetail; font.family: Theme.narrow; font.bold: true; font.pixelSize: 11 * Theme.u }
            Item { objectName: "tapeSwitch"; x: 6 * Theme.u; y: 69 * Theme.u; width: 68 * Theme.u; height: 34 * Theme.u
                Rectangle { anchors.fill: parent; radius: height/2; color: Theme.petrolDeep
                    Rectangle { x: tape.on ? parent.width-width-4*Theme.u : 4*Theme.u; y: 4*Theme.u; height: parent.height-8*Theme.u; width: height; radius: width/2
                        color: tape.on ? Theme.amber : Theme.creamHi
                        Behavior on x { NumberAnimation { duration: 95; easing.type: Easing.OutCubic } }
                    }
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: tp.call("deskTape", [!tape.on]) }
            }
            Text { x: 8 * Theme.u; y: parent.height - 69 * Theme.u; text: "SPEED (IPS)"; color: Theme.panelPrint; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 0.7 * Theme.u }
            Rectangle { x: 5 * Theme.u; y: parent.height - 51 * Theme.u; width: parent.width - 12 * Theme.u; height: 42 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: Theme.ink; border.width: Theme.u }
            Row { x: 10 * Theme.u; y: parent.height - 46 * Theme.u; spacing: 4 * Theme.u
                Repeater { model: [15, 30]
                    KeyButton { physical: !Theme.studio; dark: Theme.studio && tape.speed === modelData; inkColor: Theme.studio && tape.speed === modelData ? Theme.lcd : "transparent"
                        objectName: "tapeSpeed" + modelData; width: 42 * Theme.u; height: 32 * Theme.u; active: !Theme.studio && tape.speed === modelData; tint: Theme.brass; capColor: tape.speed === modelData ? Theme.petrol : Theme.creamLo
                        text: String(modelData); fontSize: 13 * Theme.u; onClicked: tp.call("deskTapeSpeed", [modelData]) }
                }
            }
        }
        Item { x: parent.width / 2 + 4 * Theme.u; width: parent.width / 2 - 14 * Theme.u; height: parent.height
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 14 * Theme.u; text: "DRIVE"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 14 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: 32 * Theme.u; text: "RECORD LEVEL"; color: Theme.panelDetail; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
            Sr1DriveKnob { objectName: "tapeDrive"; x: (parent.width - width) / 2; y: 52 * Theme.u; dial: 60 * Theme.u; value: tape.drive; defaultValue: 0.4
                onMoved: (v) => tp.call("deskTapeDrive", [v]) }
            Text { anchors.horizontalCenter: parent.horizontalCenter; y: parent.height - 24 * Theme.u; text: "GAIN"; color: Theme.panelPrint; font.family: Theme.narrow; font.bold: true; font.pixelSize: 10 * Theme.u; font.letterSpacing: 1 * Theme.u }
        }
    }
}
