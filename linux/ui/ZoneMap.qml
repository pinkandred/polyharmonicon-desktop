import QtQuick

// MULTI-SAMPLE map: keys across, velocity up. Every zone is a rectangle (its key range × its velocity range) labelled with its sample and root.
// Click a zone to select it. The selected zone is what the MULTI page's knobs edit.
Item {
    id: zm
    property var zones: []
    property int selected: 0
    property int lowNote: 24
    property int highNote: 108
    signal pick(int i)
    function kx(k) { return (Math.max(lowNote, Math.min(highNote + 1, k)) - lowNote) / (highNote + 1 - lowNote) * width }
    function vy(v) { return height - (v / 127) * height }
    function noteName(m) { return ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][m % 12] + (Math.floor(m / 12) - 1) }
    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u }
    // octave grid
    Repeater { model: Math.ceil((zm.highNote - zm.lowNote + 1) / 12)
        Rectangle { x: zm.kx(zm.lowNote + index * 12 + (12 - zm.lowNote % 12) % 12); width: 1; height: zm.height; color: Qt.rgba(1, 1, 1, 0.07) } }
    Repeater { model: zm.zones
        Rectangle {
            readonly property bool sel: index === zm.selected
            x: zm.kx(modelData.lowKey); width: Math.max(2, zm.kx(modelData.highKey + 1) - zm.kx(modelData.lowKey) - 1)
            y: zm.vy(modelData.highVel); height: Math.max(2, zm.vy(modelData.lowVel - 1) - zm.vy(modelData.highVel) - 1)
            color: modelData.missing ? Qt.rgba(0.8, 0.2, 0.2, 0.35) : Qt.rgba(Qt.color(Theme.track[index % 8]).r, Qt.color(Theme.track[index % 8]).g, Qt.color(Theme.track[index % 8]).b, sel ? 0.78 : 0.42)
            border.color: sel ? "#FFE2A8" : Qt.rgba(1, 1, 1, 0.35); border.width: sel ? 2 : 1; radius: 2 * Theme.u
            clip: true
            Text { x: 4 * Theme.u; y: 2 * Theme.u; width: parent.width - 6 * Theme.u; elide: Text.ElideRight; text: modelData.name; color: Theme.lcd; font.family: Theme.narrow; font.pixelSize: 9.5 * Theme.u }
            Text { x: 4 * Theme.u; y: parent.height - 14 * Theme.u; visible: parent.height > 26 * Theme.u; text: "ROOT " + zm.noteName(modelData.root); color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 9 * Theme.u }
            // root marker
            Rectangle { x: zm.kx(modelData.root) - parent.x; width: Math.max(1.5, Theme.u * 1.5); height: parent.height; color: "#FFE2A8"; opacity: 0.8; visible: modelData.root >= zm.lowNote && modelData.root <= zm.highNote }
            MouseArea { anchors.fill: parent; onClicked: zm.pick(index) }
        } }
    Text { visible: !zm.zones || zm.zones.length === 0; anchors.centerIn: parent; text: "one sample = one zone across the whole keyboard  ·  ADD ZONE for a multisample"; color: Theme.lcdFaint; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u }
    Text { x: 4 * Theme.u; y: 2 * Theme.u; text: "VEL 127"; color: Theme.lcdFaint; font.family: Theme.narrow; font.pixelSize: 8.5 * Theme.u }
    Text { x: 4 * Theme.u; y: parent.height - 12 * Theme.u; text: zm.noteName(zm.lowNote); color: Theme.lcdFaint; font.family: Theme.narrow; font.pixelSize: 8.5 * Theme.u }
    Text { x: parent.width - 36 * Theme.u; y: parent.height - 12 * Theme.u; text: zm.noteName(zm.highNote); color: Theme.lcdFaint; font.family: Theme.narrow; font.pixelSize: 8.5 * Theme.u }
}
