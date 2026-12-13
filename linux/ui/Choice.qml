import QtQuick
import QtQuick.Controls

// Petrol select field. `model` is a list of strings; emits picked(index).
Item {
    id: c
    property var model: []
    property int current: 0
    property string caption: ""           // small silk label above the value
    property string display: ""           // overrides the shown value text
    property real fontSize: 11 * Theme.u
    property bool cream: false
    signal picked(int index)
    implicitWidth: 110 * Theme.u; implicitHeight: 30 * Theme.u

    Rectangle {
        anchors.fill: parent; radius: 4 * Theme.u
        color: c.cream ? Theme.cream : "#08262A"; border.color: c.cream ? Theme.creamEdge : "#031012"; border.width: Math.max(1, Theme.u)
        Rectangle { anchors.fill: parent; anchors.margins: Theme.u; radius: 3 * Theme.u; color: "transparent"; border.color: Theme.alpha("#FFFFFF", 0.05) }
    }
    // studio skin: enamel display bezel with a brass lip around the petrol field
    BorderImage { visible: Theme.studio && !c.cream && c.height >= 34 * Theme.u; x: 0; y: 0; width: c.width * k; height: c.height * k; scale: 1 / k; readonly property real k: 3 / Math.min(1, Theme.u); transformOrigin: Item.TopLeft
        source: "assets/skin/screen-frame.png"; border { left: 40; right: 40; top: 40; bottom: 40 }
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
    Column {
        anchors.verticalCenter: parent.verticalCenter; x: (Theme.studio && !c.cream && c.height >= 34 * Theme.u ? 13 : 9) * Theme.u; spacing: -1 * Theme.u
        Text { visible: c.caption.length > 0; text: c.caption; color: c.cream ? Theme.inkFaint : Theme.screenFaint
            font.family: Theme.narrow; font.pixelSize: c.fontSize * 0.68; font.letterSpacing: 0.6; font.capitalization: Font.AllUppercase }
        Text { text: c.display.length ? c.display : (c.model.length > c.current ? c.model[c.current] : "")
            color: c.cream ? Theme.ink : Theme.screenInk; font.family: Theme.sans; font.pixelSize: c.fontSize; font.bold: true }
    }
    Canvas { width: 9 * Theme.u; height: 6 * Theme.u; anchors.right: parent.right; anchors.rightMargin: (Theme.studio && !c.cream && c.height >= 34 * Theme.u ? 12 : 8) * Theme.u; anchors.verticalCenter: parent.verticalCenter
        onPaint: { var g = getContext("2d"); g.reset(); g.fillStyle = c.cream ? Theme.inkSoft : Theme.screenDim
            g.beginPath(); g.moveTo(0, 0); g.lineTo(width, 0); g.lineTo(width / 2, height); g.closePath(); g.fill() } }
    MouseArea { anchors.fill: parent; onClicked: pop.opened ? pop.close() : pop.open() }

    Popup {
        id: pop
        width: Math.max(c.width, 130 * Theme.u); padding: Theme.u
        parent: Overlay.overlay
        // mapToItem is not reactive: place the list when it opens, not once at creation (the field may have moved since)
        onAboutToShow: {
            var p = c.mapToItem(Overlay.overlay, 0, 0)
            x = Math.min(p.x, Overlay.overlay.width - width - 4)
            y = Math.max(4, Math.min(p.y + c.height + 2 * Theme.u, Overlay.overlay.height - height - 4))
        }
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle { color: "#08262A"; radius: 4 * Theme.u; border.color: Theme.brass; border.width: Math.max(1, Theme.u) }
        contentItem: ListView {
            implicitHeight: Math.min(contentHeight, 320 * Theme.u); clip: true; model: c.model
            delegate: Rectangle {
                objectName: c.objectName ? c.objectName + "-option" + index : ""
                width: ListView.view.width; height: 26 * Theme.u
                color: ma2.containsMouse ? "#1B4746" : (index === c.current ? "#12393B" : "transparent")
                Text { anchors.verticalCenter: parent.verticalCenter; x: 8 * Theme.u; text: modelData
                    color: index === c.current ? Theme.brassHi : Theme.screenInk; font.family: Theme.sans; font.pixelSize: 11 * Theme.u }
                MouseArea { id: ma2; anchors.fill: parent; hoverEnabled: true; onClicked: { c.picked(index); pop.close() } }
            }
        }
    }
}
