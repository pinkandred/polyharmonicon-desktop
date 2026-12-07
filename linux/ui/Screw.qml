import QtQuick

// Photographed brass head seated above its recessed washer; original footprint and turn.
Item {
    id: s
    property real size: 10 * Theme.u
    property real turn: 0.4
    width: size; height: size
    Rectangle { x: -s.size * 0.07; y: s.size * 0.04; width: s.size * 1.14; height: width
        radius: width / 2; color: "#330D0B05" }
    Rectangle { x: s.size * 0.03; y: s.size * 0.12; width: s.size; height: width
        radius: width / 2; color: "#590C0903" }
    Image { anchors.fill: parent; source: Theme.studio ? "assets/skin/screw-brass.png" : "assets/physical/brass-fastener-photo.png"; mipmap: true
        rotation: s.turn * 180 / Math.PI - 25 }
}
