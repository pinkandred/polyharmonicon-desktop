import QtQuick

// A seated, molded performance pad with a small opal index window.
Item {
    id: t
    property color tint: Theme.track[0]
    property string label: ""
    property string sub: ""
    property bool dim: false          // out-of-scale / unused
    property bool accent: false       // root
    property bool held: false
    property real labelSize: 13 * Theme.u
    signal down()
    signal up()
    property bool glow: false         // lit without a finger on it (a latched modifier)
    readonly property bool lit: held || ma.pressed || glow
    readonly property bool ma_pressed: ma.pressed
    // 0 = cream at rest … 1 = illuminated in `tint`; the light comes through the cream moulding rather than replacing it
    property real restLum: 0          // a pad that is always lit (colour variation pads) rests at this level
    property real lum: lit ? 1 : restLum
    Behavior on lum { NumberAnimation { duration: lit ? 40 : 160; easing.type: Easing.OutQuad } }
    // A molded cap in a fixed mounting pocket; only the cap travels.
    readonly property color padCream: "#DBC18E"      // warm enamel, sampled against the faceplate
    readonly property color restMaterial: t.dim ? Theme.mix(padCream, Theme.petrolDeep, 0.07) : padCream
    readonly property color material: Theme.mix(restMaterial, Theme.mix(tint, "#FFF4D8", 0.18), t.lum * 0.92)
    // studio skin: generated pad bodies (Theme.padStyle: "rubber" petrol gel, "bakelite" ivory keycap, "glass" smoked back-lit glass; "classic" = the moulded cream cap below)
    readonly property string sk: Theme.studio && Theme.padStyle !== "classic" ? Theme.padStyle : ""
    property int litOverride: -1      // pick the lit art directly instead of the nearest track colour
    readonly property int litIdx: litOverride >= 0 ? litOverride : nearestLit
    readonly property int nearestLit: {
        var best = 0, bd = 1e9
        for (var i = 0; i < 8; i++) { var c = Qt.color(Theme.trackBase[i]); var d = Math.pow(c.r - tint.r, 2) + Math.pow(c.g - tint.g, 2) + Math.pow(c.b - tint.b, 2); if (d < bd) { bd = d; best = i } }
        return best
    }
    readonly property color inkOn: sk === "bakelite" ? "#22231B" : "#EFE6C8"
    // light spilling out of the pocket around a lit pad
    Halo { visible: t.lum > 0.02; z: -1; width: t.width; height: t.height; color: t.tint; amount: t.lit ? t.lum : t.lum * 0.35; cornerRadius: 6 * Theme.u; spread: 16 * Theme.u; peak: 0.30 }
    // studio skin: the pad sits in a machined pocket: dark opening, a cream lip, shadow falling in from the top and left
    Item { visible: t.sk !== ""; anchors.fill: parent
        Rectangle { anchors.fill: parent; radius: 6 * Theme.u; color: "#031012"; border.color: Theme.alpha(Theme.brassLo, 0.85); border.width: Math.max(1, Theme.u * 1.1) }
        Rectangle { anchors.fill: parent; anchors.margins: Theme.u * 1.1; radius: 5 * Theme.u; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#B0000000" } GradientStop { position: 0.3; color: "#40000000" } GradientStop { position: 1; color: "#00000000" } } }
        Rectangle { x: 2 * Theme.u; y: parent.height - 1.3 * Theme.u; width: parent.width - 4 * Theme.u; height: 1.1 * Theme.u; radius: height / 2; color: "#40FFE8C0" }
    }
    Item { id: skin; visible: t.sk !== ""
        property real travel: t.ma_pressed ? 2.4 * Theme.u : (t.lit ? 1.6 * Theme.u : 0)
        Behavior on travel { NumberAnimation { duration: 50; easing.type: Easing.OutQuad } }
        x: 3 * Theme.u; y: 2.4 * Theme.u + travel; width: parent.width - 6 * Theme.u; height: parent.height - 6 * Theme.u
        BorderImage { x: 0; y: 0; width: skin.width * 2.4; height: skin.height * 2.4; scale: 1 / 2.4; transformOrigin: Item.TopLeft
            source: t.sk !== "" ? "assets/skin/pad-" + t.sk + ".png" : ""; border { left: 40; right: 40; top: 40; bottom: 40 }
            horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
        // pressed / latched: a generated pad lit in the nearest of the eight track colours, cross-faded in
        Image { anchors.fill: parent; visible: t.lum > 0.01; opacity: t.lum; mipmap: true; smooth: true
            source: "assets/skin/pad-lit-" + t.litIdx + ".png"
            fillMode: Image.Stretch }
        // the cap catches the same top-left light as the plates: a gloss across the crown, a darker lower edge, a lit rim
        Rectangle { anchors.fill: parent; anchors.margins: Theme.u; radius: 5 * Theme.u; opacity: 1 - 0.55 * t.lum; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#24FFFFFF" } GradientStop { position: 0.28; color: "#16FFF9EF" } GradientStop { position: 0.6; color: "#22FFF9EF" } GradientStop { position: 1; color: "#38301E08" } } }
        Rectangle { x: 4 * Theme.u; y: 1.2 * Theme.u; width: parent.width - 8 * Theme.u; height: 1.2 * Theme.u; radius: height / 2; color: "#88FFFFFF"; opacity: 1 - 0.4 * t.lum }
        Rectangle {
            visible: t.lum > 0.01; opacity: t.lum
            anchors.fill: parent; anchors.margins: Theme.u
            radius: 6 * Theme.u; color: "transparent"
            border.width: Math.max(1, 2 * Theme.u); border.color: Theme.lighter(t.tint, 0.5)
        }
        // out of scale / unused
        Rectangle { x: 2.5 * Theme.u; y: 2.5 * Theme.u; width: parent.width - 5 * Theme.u; height: parent.height - 5 * Theme.u; radius: 4 * Theme.u; color: "#000000"; opacity: t.dim ? 0.35 : 0 }
        // root / selection index window
        Rectangle { visible: t.accent || t.lit; anchors.horizontalCenter: parent.horizontalCenter; y: 7 * Theme.u; width: 18 * Theme.u; height: 3 * Theme.u; radius: Theme.u
            color: t.lit ? "#FFF8E6" : Theme.coral; border.color: "#33000000"; border.width: 0.5 * Theme.u }
        Column { anchors.centerIn: parent; anchors.verticalCenterOffset: 1 * Theme.u; spacing: 1 * Theme.u
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: t.label; visible: t.label.length > 0; color: t.inkOn
                font.family: Theme.sans; font.bold: true; font.pixelSize: t.labelSize; horizontalAlignment: Text.AlignHCenter
                width: skin.width - 20 * Theme.u; elide: Text.ElideRight; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 6 }
            Text { anchors.horizontalCenter: parent.horizontalCenter; text: t.sub; visible: t.sub.length > 0; color: Theme.alpha(t.inkOn, 0.75)
                font.family: Theme.narrow; font.pixelSize: t.labelSize * 0.68 } }
    }
    Item { id: classicPad; visible: t.sk === ""; anchors.fill: parent
        Rectangle {
            anchors.fill: parent; radius: 6 * Theme.u
            color: Theme.mix("#041617", Theme.darker(t.tint, 0.35), t.lum * 0.65); border.color: Theme.mix(Theme.studio ? Theme.brassLo : "#294744", t.tint, t.lum * 0.7); border.width: Theme.studio ? 1.4 * Theme.u : Theme.u
            Rectangle { x: Theme.u; y: Theme.u; width: parent.width - 2 * Theme.u; height: 5 * Theme.u
                radius: 4 * Theme.u; color: "#020C0D" }
        }
        // The lower skirt remains visible below the crown at rest.
        Rectangle {
            x: 3 * Theme.u; y: 4 * Theme.u; width: parent.width - 6 * Theme.u; height: parent.height - 6 * Theme.u
            radius: 4 * Theme.u; color: Theme.darker(t.material, 0.42)
        }
        Rectangle {
            id: face
            x: 3 * Theme.u; y: (t.lit ? 4 : 2) * Theme.u
            width: parent.width - 6 * Theme.u; height: parent.height - 7 * Theme.u
            radius: 4 * Theme.u
            gradient: Gradient { orientation: Gradient.Vertical
                GradientStop { position: 0; color: Theme.lighter(t.material, 0.15 + 0.15 * t.lum) }
                GradientStop { position: 0.18; color: Theme.lighter(t.material, 0.06 + 0.16 * t.lum) }
                GradientStop { position: 0.55; color: Theme.lighter(t.material, 0.10 * t.lum) }
                GradientStop { position: 1; color: Theme.darker(t.material, 0.08 - 0.06 * t.lum) }
            }
            border.color: Theme.lighter(t.material, t.lit ? 0.40 : 0.24); border.width: Theme.u
            Column {
                anchors.centerIn: parent; spacing: 1 * Theme.u
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: t.label; visible: t.label.length > 0; color: "#22231B"
                    font.family: Theme.sans; font.bold: true; font.pixelSize: t.labelSize; horizontalAlignment: Text.AlignHCenter
                    width: face.width - 8 * Theme.u; elide: Text.ElideRight; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 6 }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: t.sub; visible: t.sub.length > 0; color: Theme.alpha("#22231B", 0.78)
                    font.family: Theme.narrow; font.pixelSize: t.labelSize * 0.68 }
            }
        }
    }
    MouseArea { id: ma; anchors.fill: parent; onPressed: t.down(); onReleased: t.up(); onCanceled: t.up() }
}
