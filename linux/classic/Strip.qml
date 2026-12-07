import QtQuick

// Touch strip: a ribbon under smoked glass; gesture meaning depends on the strip mode.
Item {
    id: strip
    property var info: ({ "mode": "MOD" })
    property color trackColor: Theme.pink
    property real u: 8
    signal touch(real f, bool began)
    signal end()
    property real frac: 0.5
    property bool active: false
    readonly property string mode: info.mode || "MOD"

    function ribbon(f) {   // orange→sage→petrol, matching the iPad ribbon
        var stops = [[0, 199, 128, 128], [0.5, 155, 163, 95], [1, 40, 101, 106]]
        var i = 0
        while (i < stops.length - 2 && f > stops[i + 1][0]) i++
        var a = stops[i], b = stops[i + 1]
        var t = (f - a[0]) / (b[0] - a[0])
        return Qt.rgba((a[1] + (b[1] - a[1]) * t) / 255, (a[2] + (b[2] - a[2]) * t) / 255, (a[3] + (b[3] - a[3]) * t) / 255, 1)
    }

    Rectangle {
        id: body
        anchors.fill: parent; radius: u
        gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#171A19" }
            GradientStop { position: 1; color: "#080B0B" } }
        border.color: Theme.alpha(Theme.border, 0.85); border.width: 1
        clip: true

        // graduations
        Repeater {
            model: (strip.mode === "GLIDE" || strip.mode === "SNAP" || strip.mode === "STRUM" || strip.mode === "HOLD") ? 21 : 13
            Rectangle {
                property bool pitch: strip.mode === "GLIDE" || strip.mode === "SNAP" || strip.mode === "STRUM" || strip.mode === "HOLD"
                property bool isRoot: pitch && index % 7 === 0
                width: pitch ? body.width * (isRoot ? 0.25 : 0.12) : u * 0.32
                height: pitch ? 1 : u * 0.32; radius: pitch ? 0 : height / 2
                color: Theme.alpha(Theme.surfaceHi, isRoot ? 0.62 : 0.38)
                x: pitch ? body.width - width - u * 0.2 : body.width / 2 - width / 2
                y: pitch ? body.height * (1 - index / 20) : body.height * (0.09 + index * 0.067)
            }
        }
        // light under the finger
        Rectangle {
            visible: strip.active
            width: body.width * 0.15; height: u * 7; radius: width / 2
            x: body.width * 0.43 - width / 2; y: strip.frac * body.height - height / 2
            gradient: Gradient {
                GradientStop { position: 0; color: "#00000000" }
                GradientStop { position: 0.5; color: strip.ribbon(1 - strip.frac) }
                GradientStop { position: 1; color: "#00000000" }
            }
        }
        Column {
            anchors.bottom: parent.bottom; anchors.bottomMargin: u * 0.35; anchors.horizontalCenter: parent.horizontalCenter
            Text {
                visible: info.target !== undefined
                text: "→T" + ((info.target || 0) + 1)
                color: Theme.pink; font.family: Theme.mono; font.pixelSize: Math.max(5, u * 0.85)
                anchors.horizontalCenter: parent.horizontalCenter
            }
            Text {
                text: strip.mode; color: Theme.alpha(Theme.surfaceHi, 0.6)
                font.family: Theme.mono; font.pixelSize: Math.max(5, u * 0.85)
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }
    MouseArea {
        anchors.fill: parent
        function f(m) { return Math.max(0, Math.min(1, m.y / height)) }
        onPressed: (m) => { strip.active = true; strip.frac = f(m); strip.touch(strip.frac, true) }
        onPositionChanged: (m) => { if (pressed) { strip.frac = f(m); strip.touch(strip.frac, false) } }
        onReleased: { strip.active = false; strip.end() }
        onCanceled: { strip.active = false; strip.end() }
    }
}
