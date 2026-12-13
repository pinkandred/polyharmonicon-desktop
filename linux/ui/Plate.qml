import QtQuick

// Controls mount directly into the continuous shell. Recesses share one lip profile.
Item {
    id: p
    property real radius: 12 * Theme.u
    property bool inset: false
    property bool screws: false
    default property alias content: inner.data
    Rectangle {
        visible: p.inset; anchors.fill: parent; radius: p.radius
        color: Theme.shellShadow; border.color: "#847995"
        Rectangle { anchors.fill: parent; anchors.topMargin: 3*Theme.u; radius: p.radius; color: Theme.night ? "#213957" : Theme.darker(Theme.shell,0.05) }
    }
    Item { id: inner; anchors.fill: parent }
}
