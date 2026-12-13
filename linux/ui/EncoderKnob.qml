import QtQuick

// The supplied encoder: a static collar with its printed scale (assets/physical/enc-ring-*.png, ten enamel colours) and a petrol cap with a brass bezel and
// ivory index bar (enc-cap-*.png) that turns about the exact centre. value 0…1 sweeps −135° … +135°. The collar colour nearest to `tint` is used.
Item {
    id: k
    property real value: 0
    property color tint: Theme.brass
    property bool dragging: false
    // style: "flat" = the supplied flat enamel-ring knobs (enc-flat-*.png, colour nearest to `tint`, index bar turns);
    //        "brass" / "bakelite" = generated studio knobs (assets/skin; brass-collared petrol cap / knurled cream skirt);
    //        "teal" = the pointer knob on the printed collar; "classic" = collar + petrol cap.
    property string style: Theme.studio ? "brass" : "flat"
    readonly property var swatches: [
        { n: "mint", c: "#6FC0A0" }, { n: "forest", c: "#2F6B52" }, { n: "mustard", c: "#E2B940" }, { n: "coral", c: "#E0725A" }, { n: "sky", c: "#86AFD6" },
        { n: "sage", c: "#A5CC9A" }, { n: "lavender", c: "#B49AD6" }, { n: "orange", c: "#F2A06E" }, { n: "pink", c: "#EE86A6" }, { n: "petrol", c: "#1F4A4A" } ]
    property string ring: Qt.colorEqual(tint, "#FFE9A0") ? "mustard" : "petrol"   // flat style: dark ring everywhere, mustard while an LFO is armed ("" = nearest swatch to `tint`)
    readonly property bool scaled: style === "flat" || style === "brass" || style === "bakelite"   // styles that print the tick scale around the disc
    readonly property real discFrac: 0.78  // flat style: disc size inside the box; the margin carries the printed scale
    readonly property string flatPick: ring !== "" ? ring : nearestPick
    readonly property string nearestPick: {
        var best = "mustard", bd = 1e9
        for (var i = 0; i < swatches.length; i++) {
            var c = Qt.color(swatches[i].c)
            var d = Math.pow(c.r - tint.r, 2) + Math.pow(c.g - tint.g, 2) + Math.pow(c.b - tint.b, 2)
            if (d < bd) { bd = d; best = swatches[i].n }
        }
        return best
    }
    readonly property string pick: "cream"     // collar colour of the teal / classic styles
    readonly property real capFrac: pick === "cream" ? 0.7125 : 0.708
    property real angle: -135 + Math.max(0, Math.min(1, value)) * 270
    Behavior on angle { enabled: !k.dragging; NumberAnimation { duration: 45 } }
    Canvas { visible: k.scaled; anchors.fill: parent
        onWidthChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            var cx = width / 2, cy = height / 2, R = width / 2
            c.strokeStyle = "rgba(40,34,24,0.62)"; c.lineCap = "round"
            for (var i = 0; i <= 10; i++) {
                var a = (-135 + i * 27 - 90) * Math.PI / 180, end = (i === 0 || i === 5 || i === 10)
                c.lineWidth = Math.max(1, width * (end ? 0.036 : 0.026))
                var r0 = R * (end ? 0.84 : 0.88), r1 = R * 0.97
                c.beginPath(); c.moveTo(cx + Math.cos(a) * r0, cy + Math.sin(a) * r0); c.lineTo(cx + Math.cos(a) * r1, cy + Math.sin(a) * r1); c.stroke()
            }
        } }
    Rectangle { visible: k.scaled; x: k.width * (0.5 - k.discFrac / 2 + 0.03); y: k.height * (0.5 - k.discFrac / 2 + 0.06); width: k.width * k.discFrac * 0.97; height: width; radius: width / 2; color: "#66000000" }
    Rectangle {
        visible: k.style === "brass" || k.style === "bakelite"
        anchors.centerIn: parent; width: k.width*k.discFrac; height: width; radius: width/2
        color: "#191425"; border.color: "#0D0914"
        Rectangle {
            anchors.fill: parent; anchors.margins: 2*Theme.u; radius: width/2
            gradient: Gradient {
                GradientStop { position: 0; color: "#8C809E" }
                GradientStop { position: 0.15; color: Theme.darkKey }
                GradientStop { position: 1; color: Theme.petrol }
            }
        }
        Item { anchors.fill: parent; rotation: k.angle
            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: Theme.u; width: Math.max(2,2.5*Theme.u)
                height: parent.height*0.36; radius: width/2; color: Theme.lcd }
        }
    }
    // an LFO is waiting for a target: the knob's tint comes in as the armed highlight
    Rectangle { visible: k.scaled && Qt.colorEqual(k.tint, "#FFE9A0"); anchors.centerIn: parent; width: k.width * k.discFrac * 1.1; height: width; radius: width / 2
        color: "transparent"; border.color: "#FFE9A0"; border.width: Math.max(1.5, k.width * 0.035); opacity: 0.9 }
    Image { visible: k.style === "flat"; width: k.width * k.discFrac; height: width; x: (k.width - width) / 2; y: x; source: "assets/physical/enc-flat-" + k.flatPick + ".png"; mipmap: true; smooth: true; rotation: k.angle }
    Rectangle { visible: k.style === "teal"; x: k.width * 0.12; y: k.height * 0.15; width: k.width * 0.74; height: width; radius: width / 2; color: "#66000000" }
    Rectangle { visible: k.style === "classic"; x: k.width * 0.04; y: k.height * 0.09; width: k.width * 0.94; height: width; radius: width / 2; color: "#55000000" }
    Image { visible: k.style === "teal" || k.style === "classic"; anchors.fill: parent; source: "assets/physical/enc-ring-" + k.pick + ".png"; mipmap: true; smooth: true }
    Image { visible: k.style === "teal"; width: k.width * 0.9; height: width; x: (k.width - width) / 2; y: x; source: "assets/physical/enc-knob-teal.png"; mipmap: true; smooth: true; rotation: k.angle }
    Image { visible: k.style === "classic"; width: k.width * k.capFrac; height: width; x: (k.width - width) / 2; y: x
        source: "assets/physical/enc-cap-" + k.pick + ".png"; mipmap: true; smooth: true; rotation: k.angle }
}
