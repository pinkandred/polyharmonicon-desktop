import QtQuick

// Ivory and plum keycaps share the same press travel.
Item {
    id: b
    property string text: ""
    property bool active: false
    property bool dark: false
    property color tint: Theme.modeHot
    property color inkColor: "transparent"
    property real fontSize: 11 * Theme.u
    property bool bold: true
    readonly property color activeInk: (0.299 * tint.r + 0.587 * tint.g + 0.114 * tint.b) > 0.55 ? Theme.ink : Theme.creamHi
    property string symbol: ""
    readonly property bool roundKey: symbol !== "" && width > 60*Theme.u
    property bool physical: false

    // active = the key glows; hit area, signals and object names are unchanged.
    property url art: ""
    property url artLit: ""            // optional illuminated version, shown while `active` (cross-faded)
    readonly property bool useArt: art.toString() !== ""
    property color capColor: active ? tint : (dark ? "#235B4E" : "#E4CFA0")

    readonly property bool skinned: Theme.studio && !physical && !useArt && height >= 16 * Theme.u
    property alias hovered: ma.containsMouse
    property alias pressed: ma.pressed
    signal clicked()
    signal pressedDown()
    signal releasedUp()
    default property alias extra: slot.data
    implicitWidth: 60 * Theme.u; implicitHeight: 28 * Theme.u
    property real dip: physical ? (ma.pressed ? 2.6 : (active ? 1.5 : 0)) * Theme.u : (ma.pressed ? Math.min(3*Theme.u, height*0.08) : 0)
    Behavior on dip { enabled: b.physical || b.skinned; NumberAnimation { duration: 45; easing.type: Easing.OutQuad } }

    Rectangle { visible: b.physical && !b.useArt; anchors.fill: parent; anchors.margins: -1 * Theme.u
        radius: 3 * Theme.u; color: "#2B281B"; border.color: "#AE9871"; border.width: Theme.u }
    Rectangle { visible: b.physical && !b.useArt; x: Theme.u; y: (3.5 - b.dip / Theme.u * 0.6) * Theme.u
        width: b.width; height: b.height; radius: 4 * Theme.u; color: "#260F0C06" }
    Rectangle { visible: b.physical && !b.useArt; x: 0.5 * Theme.u; y: (2.5 - b.dip / Theme.u * 0.5) * Theme.u
        width: b.width; height: b.height; radius: 4 * Theme.u; color: "#550E0B04" }

    // studio skin: a lit key (active / playing / recording) spills light onto the panel around it
    property color glowColor: physical ? Theme.lighter(capColor, 0.25) : Theme.amber
    property real glowAmount: 1
    Halo { z: -3; visible: Theme.studio && b.active
        readonly property real kw: b.useArt ? artImg.paintedWidth : b.width; readonly property real kh: b.useArt ? artImg.paintedHeight : b.height
        x: (b.width - kw) / 2; y: (b.height - kh) / 2; width: kw; height: kh
        color: b.glowColor; amount: b.glowAmount; cornerRadius: 6 * Theme.u; spread: 20 * Theme.u; peak: b.skinned ? 0.08 : 0.34 }
    Rectangle {
        visible: b.roundKey || (b.skinned && b.height >= 36*Theme.u)
        x: 1.2*Theme.u; y: 3*Theme.u-b.dip; width: b.width+2*Theme.u; height: b.height+2*Theme.u
        radius: b.roundKey ? width/2 : 6*Theme.u; color: "#35251E36"
    }
    Rectangle {
        visible: b.roundKey; anchors.fill: parent; anchors.margins: -3*Theme.u
        radius: width/2; color: "#50455F"; border.color: "#F3F0FF"
    }
    opacity: enabled ? 1 : 0.43
    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha("#000000", 0.32); anchors.topMargin: Theme.u * 1.8; visible: !b.roundKey && !b.physical && !ma.pressed && !b.useArt }
    Rectangle {
        id: face
        visible: !b.useArt
        anchors.fill: parent; anchors.topMargin: b.dip; anchors.bottomMargin: -b.dip; radius: b.roundKey ? width/2 : 5*Theme.u
        readonly property color resin: b.symbol === "record" ? (b.active ? "#FF5066" : "#FFA3A2") : b.active ? Theme.amber : b.dark ? Theme.darkKey : Theme.keyFace
        color: b.physical ? b.capColor : Theme.darker(resin, 0.35)
        border.width: 1; border.color: "#211C32"
        Rectangle {
            anchors.fill: parent; anchors.margins: 1
            anchors.bottomMargin: Math.max(1, Math.min(5*Theme.u, b.height*0.11) - b.dip)
            radius: b.roundKey ? width/2 : 4*Theme.u
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.lighter(face.resin, 0.38) }
                GradientStop { position: 0.12; color: Theme.lighter(face.resin, 0.07) }
                GradientStop { position: 0.88; color: face.resin }
                GradientStop { position: 1; color: Theme.darker(face.resin, 0.13) }
            }
        }
        Loader {
            active: b.symbol !== ""
            width: Math.min(b.width, b.height)*0.35; height: width
            anchors.centerIn: parent; anchors.verticalCenterOffset: -1.6*Theme.u
            sourceComponent: Component {
                Canvas {
                    onWidthChanged: requestPaint()
                    onHeightChanged: requestPaint()
                    onPaint: {
                        var c = getContext("2d")
                        c.reset()
                        c.fillStyle = Theme.ink
                        if (b.symbol === "record") {
                            c.beginPath()
                            c.arc(width/2,height/2,width*0.46,0,2*Math.PI)
                            c.fill()
                        } else if (b.symbol === "stop") {
                            c.fillRect(width*0.1,height*0.1,width*0.8,height*0.8)
                        } else {
                            var rewind = b.symbol === "rewind"
                            for (var i=0; i<(rewind ? 2 : 1); ++i) {
                                var x = rewind ? width*(0.5+i*0.59) : width*0.15
                                c.beginPath()
                                c.moveTo(x,0)
                                c.lineTo(x + width*(rewind ? -0.61 : 0.88),height/2)
                                c.lineTo(x,height)
                                c.closePath()
                                c.fill()
                            }
                        }
                    }
                }
            }
        }
        Loader { anchors.fill: parent; active: b.physical; sourceComponent: physicalCap }
        Text {
            anchors.centerIn: parent; anchors.verticalCenterOffset: -Theme.u; text: b.text; visible: b.text.length > 0
            color: b.inkColor.a > 0 ? b.inkColor : (b.active ? (b.skinned ? Theme.ink : b.activeInk) : (b.dark ? Theme.screenInk : Theme.ink))
            font.family: Theme.sans; font.bold: b.bold; font.pixelSize: b.fontSize; font.letterSpacing: 0.65 * Theme.u
        }
        Rectangle { visible: !b.physical && b.hovered && b.enabled; anchors.fill: parent; anchors.margins: Theme.u; radius: face.radius
            color: ma.pressed ? "#20000000" : "#0FFFFFFF"; border.color: "#38EEE6CF"; border.width: Theme.u }
        Item { id: slot; anchors.fill: parent }
    }
    Item {
        id: artKey
        visible: b.useArt; anchors.fill: parent
        Image { id: artImg; source: b.art; anchors.fill: parent; fillMode: Image.PreserveAspectFit; mipmap: true; smooth: true
            anchors.topMargin: ma.pressed ? 2.2 * Theme.u : 0; anchors.bottomMargin: ma.pressed ? -2.2 * Theme.u : 0 }
        Image { visible: b.artLit.toString() !== ""; source: b.artLit; anchors.fill: parent; fillMode: Image.PreserveAspectFit; mipmap: true; smooth: true
            anchors.topMargin: ma.pressed ? 2.2 * Theme.u : 0; anchors.bottomMargin: ma.pressed ? -2.2 * Theme.u : 0
            opacity: b.active ? 1 : 0; Behavior on opacity { NumberAnimation { duration: 90 } } }
        // contact shadow under the raised key; it closes up when the key is pressed
        Rectangle { z: -1; x: (parent.width - artImg.paintedWidth) / 2 + 3 * Theme.u; y: (parent.height - artImg.paintedHeight) / 2 + artImg.paintedHeight * 0.80
            width: artImg.paintedWidth - 6 * Theme.u; height: Math.max(2, artImg.paintedHeight * (ma.pressed ? 0.08 : 0.15)); radius: height / 2; color: "#59000000" }
        Rectangle { visible: ma.pressed; x: artImg.x + (parent.width - artImg.paintedWidth) / 2; y: (parent.height - artImg.paintedHeight) / 2 + 2.2 * Theme.u
            width: artImg.paintedWidth; height: artImg.paintedHeight; radius: 8 * Theme.u; color: "#2E000000" }
        Rectangle { visible: b.active && !ma.pressed; x: (parent.width - artImg.paintedWidth) / 2; y: (parent.height - artImg.paintedHeight) / 2
            width: artImg.paintedWidth; height: artImg.paintedHeight; radius: 8 * Theme.u
            gradient: Gradient { GradientStop { position: 0; color: "#38FFF2C8" } GradientStop { position: 1; color: "#00FFF2C8" } } }
        Rectangle { visible: b.hovered && !ma.pressed; x: (parent.width - artImg.paintedWidth) / 2; y: (parent.height - artImg.paintedHeight) / 2
            width: artImg.paintedWidth; height: artImg.paintedHeight; radius: 8 * Theme.u; color: "#12FFFFFF" }
    }
    MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true
        onPressed: b.pressedDown(); onReleased: b.releasedUp(); onClicked: b.clicked() }
    Component {
        id: physicalCap
        HardwareButtonCap { capColor: b.capColor; hovered: b.hovered; depressed: b.pressed || b.active }
    }
}
