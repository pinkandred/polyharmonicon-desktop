import QtQuick

// Deep petrol working surface (the display / sequencer bed). Machined edge, no glow.
Item {
    id: w
    property real radius: 12 * Theme.u
    default property alias content: inner.data
    property alias clipContent: inner.clip
    Rectangle { anchors.fill: parent; anchors.topMargin: -Theme.u * 0.7; anchors.bottomMargin: -Theme.u * 0.7; radius: w.radius + 1; color: Theme.alpha("#FFFFFF", 0.35) }
    Rectangle {
        anchors.fill: parent; radius: w.radius
        gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: Theme.petrolLo } GradientStop { position: 0.08; color: Theme.petrol } GradientStop { position: 1; color: Theme.petrolLo } }
        border.color: "#120E20"; border.width: Math.max(1.5, Theme.u * 1.3)
    }
    // studio skin: the screen is recessed. Shadow falls from the top and left lips into the glass, with a faint light on the lower lip, and a glass sheen across the upper half
    Item { visible: Theme.studio; anchors.fill: parent; anchors.margins: Theme.u * 1.3; clip: true
        Rectangle { width: parent.width; height: 16 * Theme.u; gradient: Gradient { GradientStop { position: 0; color: "#8C000000" } GradientStop { position: 0.35; color: "#40000000" } GradientStop { position: 1; color: "#00000000" } } }
        Rectangle { width: 12 * Theme.u; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal; GradientStop { position: 0; color: "#66000000" } GradientStop { position: 1; color: "#00000000" } } }
        Rectangle { x: parent.width - 8 * Theme.u; width: 8 * Theme.u; height: parent.height; gradient: Gradient { orientation: Gradient.Horizontal; GradientStop { position: 0; color: "#00000000" } GradientStop { position: 1; color: "#38000000" } } }
        Rectangle { y: parent.height - 8 * Theme.u; width: parent.width; height: 8 * Theme.u; gradient: Gradient { GradientStop { position: 0; color: "#00000000" } GradientStop { position: 1; color: "#30000000" } } }
    }
    Rectangle { visible: Theme.studio; anchors.fill: parent; anchors.margins: Theme.u * 2; radius: w.radius; gradient: Gradient { orientation: Gradient.Vertical
        GradientStop { position: 0; color: "#12FFFFFF" } GradientStop { position: 0.22; color: "#07FFFFFF" } GradientStop { position: 0.5; color: "#00FFFFFF" } GradientStop { position: 1; color: "#00FFFFFF" } } }
    Item { id: inner; anchors.fill: parent; anchors.margins: Theme.u * 1.3 }
    Rectangle { anchors.fill: parent; radius: w.radius; color: "transparent"; border.width: Math.max(1, 2*Theme.u); border.color: "#181326" }
}
