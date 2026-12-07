import QtQuick
Item {
    id: p
    property var st
    property string uiMode: "PLAY"
    signal call(string name, var args)
    Well { anchors.fill: parent
        Text { anchors.centerIn: parent; text: p.uiMode + " · TRACK " + (st.track + 1) + " · " + st.trackType.toUpperCase(); color: Theme.screenInk; font.family: Theme.sans; font.pixelSize: 24 * Theme.u } }
}
