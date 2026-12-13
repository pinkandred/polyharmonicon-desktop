import QtQuick

// Shallow physical key. Cream by default; `dark` = petrol key for use on working surfaces.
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
    // Explicit opt-in: menus, mode navigation and generative controls retain the old skin.
    property bool physical: false
    // A supplied photographic key (glyph and brass bezel baked in): drawn instead of the procedural cap. Pressed = the key sinks and darkens,
    // active = the key glows; hit area, signals and object names are unchanged.
    property url art: ""
    property url artLit: ""            // optional illuminated version, shown while `active` (cross-faded)
    readonly property bool useArt: art.toString() !== ""
    property color capColor: active ? tint : (dark ? "#235B4E" : "#E4CFA0")
    // studio skin: generated brass-bezel keycap (9-sliced at half scale); physical / art keys keep their own caps
    readonly property bool skinned: Theme.studio && !physical && !useArt && height >= 16 * Theme.u
    property alias hovered: ma.containsMouse
    property alias pressed: ma.pressed
    signal clicked()
    signal pressedDown()
    signal releasedUp()
    default property alias extra: slot.data
    implicitWidth: 60 * Theme.u; implicitHeight: 28 * Theme.u
    property real dip: physical ? (ma.pressed ? 2.6 : (active ? 1.5 : 0)) * Theme.u : (ma.pressed ? Theme.u * 1.0 : 0)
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
        color: b.glowColor; amount: b.glowAmount; cornerRadius: 6 * Theme.u; spread: 20 * Theme.u; peak: b.skinned ? 0.19 : 0.34 }
    opacity: enabled ? 1 : 0.43
    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha("#000000", 0.32); anchors.topMargin: Theme.u * 1.8; visible: !b.physical && !ma.pressed && !b.useArt }
    Rectangle {
        id: face
        visible: !b.useArt
        anchors.fill: parent; anchors.topMargin: b.dip; anchors.bottomMargin: -b.dip; radius: 4 * Theme.u
        gradient: b.skinned ? null : skinGradient
        property Gradient skinGradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: b.physical ? Theme.lighter(b.capColor, 0.10) : (b.active ? Theme.lighter(b.tint, 0.12) : (b.dark ? "#16403F" : Theme.creamHi)) }
            GradientStop { position: 1; color: b.physical ? Theme.darker(b.capColor, 0.30) : (b.active ? Theme.darker(b.tint, 0.10) : (b.dark ? "#0C2A2B" : Theme.creamLo)) } }
        color: "transparent"
        border.color: b.physical ? Theme.darker(b.capColor, 0.45) : (b.active ? Theme.darker(b.tint, 0.4) : (b.dark ? "#031012" : Theme.creamEdge)); border.width: b.skinned ? 0 : Math.max(1, Theme.u * 0.9)
        BorderImage { visible: b.skinned; x: 0; y: 0; z: -2
            source: "assets/skin/" + (b.dark ? "key-dark.png" : "key-cream.png")
            border { left: 28; right: 28; top: 28; bottom: 28 }
            // drawn at 2x and scaled to half so the bezel stays fine and crisp at any window size
            // short keys (< 22 units) are drawn at 3.2x so the brass bezel gets proportionally thinner
            readonly property real k: (b.height >= 22 * Theme.u ? 3 : 4.6) / Math.min(1, Theme.u)
            width: parent.width * k; height: parent.height * k; scale: 1 / k; transformOrigin: Item.TopLeft
            horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
        // Keep the bezel fixed while the diffuser illuminates.
        Rectangle {
            visible: b.skinned && b.active
            anchors.fill: parent; anchors.margins: Math.max(2, 3 * Theme.u)
            radius: 2 * Theme.u
            gradient: Gradient {
                GradientStop { position: 0; color: "#FFE7A3" }
                GradientStop { position: 0.24; color: Theme.amber }
                GradientStop { position: 0.78; color: "#F8B247" }
                GradientStop { position: 1; color: "#C58132" }
            }
        }
        Rectangle { visible: !b.skinned; anchors.fill: parent; anchors.margins: Theme.u * 0.9; radius: 3 * Theme.u; color: "transparent"
            border.color: Theme.alpha("#FFFFFF", b.physical ? 0.10 : (b.dark ? 0.06 : 0.4)); border.width: 1 }
        Loader { anchors.fill: parent; active: b.physical; sourceComponent: physicalCap }
        Text {
            anchors.centerIn: parent; text: b.text; visible: b.text.length > 0
            color: b.inkColor.a > 0 ? b.inkColor : (b.active ? (b.skinned ? Theme.ink : b.activeInk) : (b.dark ? Theme.screenInk : Theme.ink))
            font.family: Theme.sans; font.bold: b.bold; font.pixelSize: b.fontSize; font.letterSpacing: 0.65 * Theme.u
        }
        Rectangle { visible: !b.physical && b.hovered && b.enabled; anchors.fill: parent; anchors.margins: Theme.u; radius: 3 * Theme.u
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
