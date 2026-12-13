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
        color: "#AFA6C3"; border.color: "#847995"
        Rectangle { anchors.fill: parent; anchors.topMargin: 3*Theme.u; radius: p.radius; color: "#B9B1CC" }
    }
    Item { id: inner; anchors.fill: parent }
}
