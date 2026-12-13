import QtQuick

// A cream faceplate panel with a soft bevel and optional corner screws.
Item {
    id: p
    property real radius: 8 * Theme.u
    property bool screws: false
    property bool inset: false          // recessed cream (a well in the faceplate) instead of a raised plate
    default property alias content: inner.data
    // studio skin: the plate stands proud of the chassis: a wide soft shadow falling down and to the right (light from the top left)
    Repeater { model: Theme.studio && !p.inset ? [{ g: 14, a: 0.05 }, { g: 9, a: 0.07 }, { g: 5.5, a: 0.10 }, { g: 2.5, a: 0.14 }] : []
        Rectangle { x: -modelData.g * 0.35 * Theme.u + modelData.g * 0.55 * Theme.u; y: -modelData.g * 0.35 * Theme.u + modelData.g * 0.95 * Theme.u
            width: p.width + modelData.g * 0.7 * Theme.u; height: p.height + modelData.g * 0.7 * Theme.u
            radius: p.radius + modelData.g * 0.5 * Theme.u; color: Theme.alpha("#000000", modelData.a) } }
    // Soft contact falloff and the enamel panel's lower wall, behind its unchanged face.
    Rectangle { visible: !p.inset; x: 0; y: 3 * Theme.u; width: p.width + 2 * Theme.u; height: p.height + 2 * Theme.u
        radius: p.radius + Theme.u; color: "#16000000" }
    Rectangle { visible: !p.inset; x: 0.5 * Theme.u; y: 2 * Theme.u; width: p.width + Theme.u; height: p.height + Theme.u
        radius: p.radius; color: "#36000000" }
    Rectangle { visible: !p.inset; x: 0; y: 2.3 * Theme.u; width: p.width; height: p.height
        radius: p.radius; color: "#7E6743"; border.color: "#433B2A"; border.width: 0.7 * Theme.u }
    Rectangle { anchors.fill: parent; radius: p.radius; color: Theme.alpha("#000000", p.inset ? 0 : 0.35)
        anchors.topMargin: 2 * Theme.u; anchors.leftMargin: 0.5 * Theme.u; anchors.rightMargin: -0.5 * Theme.u; anchors.bottomMargin: -2 * Theme.u }
    Rectangle {
        anchors.fill: parent; radius: p.radius
        gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: p.inset ? Theme.creamLo : Theme.creamHi }
            GradientStop { position: 1; color: p.inset ? Theme.cream : Theme.creamLo } }
        border.color: Theme.creamEdge; border.width: Math.max(1, Theme.u * 0.9)
    }
    Rectangle { visible: !p.inset; anchors.fill: parent; anchors.margins: Theme.u * 1.2; radius: Math.max(1, p.radius - Theme.u)
        color: "transparent"; border.color: Theme.alpha("#FFFFFF", 0.35); border.width: 1 }
    // A nine-sliced manufactured enamel panel; contents retain their original geometry.
    BorderImage {
        visible: !p.inset; anchors.fill: parent
        source: "assets/physical/cream-plate-warm.png"
        border { left: 6; right: 6; top: 6; bottom: 6 }
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch
    }
    // studio skin: generated enamel plate with a brass bezel line (9-sliced at half scale)
    BorderImage { visible: Theme.studio && !p.inset; x: 0; y: 0
        source: "assets/skin/plate.png"; border { left: 26; right: 26; top: 26; bottom: 26 }
        width: parent.width * 2; height: parent.height * 2; scale: 0.5; transformOrigin: Item.TopLeft
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
    // Broad champagne reflection over the textured plate.
    Rectangle {
        visible: !p.inset; anchors.fill: parent; anchors.margins: 6 * Theme.u
        radius: Math.max(1, p.radius - 4 * Theme.u)
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#557C796E" }
            GradientStop { position: 0.24; color: "#68FFFBEF" }
            GradientStop { position: 0.64; color: "#63878072" }
            GradientStop { position: 1; color: "#46E7E7D9" }
        }
    }
    Rectangle { visible: !p.inset; anchors.fill: parent; anchors.margins: 6 * Theme.u
        radius: Math.max(1, p.radius - 4 * Theme.u)
        gradient: Gradient {
            GradientStop { position: 0; color: "#0AFFF7DC" }
            GradientStop { position: 0.28; color: "#00FFF7DC" }
            GradientStop { position: 0.78; color: "#001D1508" }
            GradientStop { position: 1; color: "#0A1D1508" }
        }
    }
    Rectangle { visible: !p.inset; x: 5 * Theme.u; y: 1.3 * Theme.u; width: Math.max(0, p.width - 10 * Theme.u); height: 0.65 * Theme.u
        color: "#B3FFF1CE" }
    // studio skin: one light from the top left. A broad falloff across the whole plate, then a lit top/left edge and a shaded bottom/right edge (a real bevel).
    Item { visible: Theme.studio && !p.inset; anchors.fill: parent; anchors.margins: 1 * Theme.u
        Rectangle { anchors.fill: parent; radius: p.radius; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#26FFF4D8" } GradientStop { position: 0.45; color: "#00FFF4D8" } GradientStop { position: 1; color: "#1E2A1A08" } } }
        Rectangle { anchors.fill: parent; radius: p.radius; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#1CFFF4D8" } GradientStop { position: 0.4; color: "#00FFF4D8" } GradientStop { position: 1; color: "#1A2A1A08" } } }
        Rectangle { x: p.radius * 0.5; width: parent.width - p.radius; height: 1.6 * Theme.u; radius: height / 2; color: "#99FFF8E4" }
        Rectangle { y: p.radius * 0.5; width: 1.4 * Theme.u; height: parent.height - p.radius; radius: width / 2; color: "#70FFF8E4" }
        Rectangle { x: p.radius * 0.5; y: parent.height - 1.8 * Theme.u; width: parent.width - p.radius; height: 1.8 * Theme.u; radius: height / 2; color: "#664A3418" }
        Rectangle { x: parent.width - 1.6 * Theme.u; y: p.radius * 0.5; width: 1.6 * Theme.u; height: parent.height - p.radius; radius: width / 2; color: "#554A3418" }
    }
    Item { id: inner; anchors.fill: parent }
    Repeater {
        model: p.screws ? 4 : 0
        Screw { size: 9 * Theme.u; turn: index * 0.9 + 0.3
            x: (index % 2 === 0) ? 7 * Theme.u : p.width - width - 7 * Theme.u
            y: index < 2 ? 7 * Theme.u : p.height - height - 7 * Theme.u }
    }
}
