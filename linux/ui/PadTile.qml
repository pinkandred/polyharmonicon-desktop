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
    property int litOverride: -1
    readonly property color resting: dim ? "#8B849E" : accent ? Theme.rootFace : Theme.keyFace
    readonly property color resin: Theme.mix(resting, litOverride >= 0 ? Theme.track[litOverride] : tint, lum)
    readonly property real corner: Math.min(height*0.2, 10*Theme.u)
    property real travel: (ma.pressed ? 3.5 : lit ? 2 : 0)*Theme.u
    Behavior on travel { NumberAnimation { duration: 48; easing.type: Easing.OutQuad } }
    Rectangle { anchors.fill: parent; radius: t.corner; color: "#100D19"; border.color: "#50465F" }
    Rectangle {
        x: 2*Theme.u; y: 1.5*Theme.u + t.travel; width: parent.width-4*Theme.u; height: parent.height-y-3*Theme.u
        radius: t.corner; color: Theme.darker(t.resin,0.43)
        Rectangle {
            anchors.fill: parent; anchors.bottomMargin: Math.max(0,5*Theme.u-t.travel); radius: t.corner
            gradient: Gradient {
                GradientStop { position: 0; color: Theme.lighter(t.resin,0.72) }
                GradientStop { position: 0.08; color: Theme.lighter(t.resin,0.19) }
                GradientStop { position: 0.64; color: t.resin }
                GradientStop { position: 0.94; color: Theme.darker(t.resin,0.075) }
                GradientStop { position: 1; color: Theme.darker(t.resin,0.22) }
            }
            border.color: t.lit ? "#FAFFE2" : "#60FFFFFF"; border.width: Math.max(1,Theme.u)
            Rectangle {
                visible: t.accent || t.lit; anchors.left: parent.left; anchors.leftMargin: 8*Theme.u
                y: 8*Theme.u; width: 6*Theme.u; height: width; radius: width/2; color: t.lit ? "#FFFFFF" : Theme.ink
            }
            Column { anchors.centerIn: parent; width: parent.width-14*Theme.u
                Text { text: t.label; width: parent.width; horizontalAlignment: Text.AlignHCenter; color: Theme.ink
                    font.family: Theme.sans; font.bold: true; font.pixelSize: t.labelSize; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 6; elide: Text.ElideRight }
                Text { text: t.sub; visible: text.length > 0; width: parent.width; horizontalAlignment: Text.AlignHCenter
                    color: Theme.inkSoft; font.family: Theme.mono; font.pixelSize: t.labelSize*0.65; elide: Text.ElideRight }
            }
        }
    }
    MouseArea { id: ma; anchors.fill: parent; onPressed: t.down(); onReleased: t.up(); onCanceled: t.up() }
}
