import QtQuick

// macOS STRUM: a concealed optical bank feeding opal material under smoked glass.
// Geometry, controls and musical gestures match the shared desktop strip.
// Meaning of the gesture comes from the engine (strum / glide / scrub / morph…), see `st.strip.mode`.
Plate {
    id: sp
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    radius: 8 * Theme.u

    Text { anchors.horizontalCenter: parent.horizontalCenter; y: 9 * Theme.u; text: "STRUM"; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }

    Rectangle {
        id: slot
        objectName: "strumSlot"
        x: 12 * Theme.u; y: 38 * Theme.u; width: parent.width - 24 * Theme.u; height: parent.height - 38 * Theme.u - 158 * Theme.u
        radius: 7 * Theme.u; color: "#02090A"; border.color: "#020B0C"; border.width: Theme.u * 1.6
        clip: true
        // Deep tinted substrate. The untouched window reveals no chamber outlines.
        Rectangle { anchors.fill: parent; anchors.margins: 1.6 * Theme.u; radius: 5 * Theme.u
            gradient: Gradient { orientation: Gradient.Horizontal
                GradientStop { position: 0; color: "#02090A" }
                GradientStop { position: 0.26; color: "#071516" }
                GradientStop { position: 0.7; color: "#061112" }
                GradientStop { position: 1; color: "#020708" } }
        }
        StrumOpticalCells {
            id: field
            objectName: "strumOpticalCells"
            anchors.fill: parent; anchors.margins: 2.5 * Theme.u
        }
        Connections {
            target: panel
            function onStrumNote(degree) { field.note(degree) }
        }
        Rectangle {
            anchors.fill: parent; anchors.margins: 2.5 * Theme.u; radius: 4.5 * Theme.u
            gradient: Gradient {
                GradientStop { position: 0; color: "#50000304" }
                GradientStop { position: 0.035; color: "#0AC5CFBC" }
                GradientStop { position: 0.16; color: "#04C5CFBC" }
                GradientStop { position: 0.65; color: "#10000304" }
                GradientStop { position: 1; color: "#40000304" }
            }
        }
        Rectangle { x: 2 * Theme.u; y: 7 * Theme.u; width: 1.1 * Theme.u; height: parent.height - 14 * Theme.u
            radius: width / 2; color: "#254C625D" }
        Rectangle { x: parent.width - 3 * Theme.u; y: 8 * Theme.u; width: 0.65 * Theme.u; height: parent.height - 16 * Theme.u
            color: "#162A403B" }
        Rectangle { x: 7 * Theme.u; y: 2 * Theme.u; width: parent.width - 14 * Theme.u; height: 1 * Theme.u
            color: "#020606" }
        Rectangle { x: 7 * Theme.u; y: parent.height - 2 * Theme.u; width: parent.width - 14 * Theme.u; height: 0.7 * Theme.u
            color: "#38433D2B" }
        MouseArea {
            id: ma
            anchors.fill: parent
            function f(m) { return Math.max(0, Math.min(1, m.y / height)) }
            function fx(m) { return Math.max(0, Math.min(1, m.x / width)) }
            // Music receives the original gesture immediately; optical decay is cosmetic.
            onPressed: (m) => { field.begin(fx(m), f(m)); sp.call("stripTouch", [f(m), true]) }
            onPositionChanged: (m) => { if (pressed) { field.follow(fx(m), f(m)); sp.call("stripTouch", [f(m), false]) } }
            onReleased: { field.release(); sp.call("stripEnd", []) }
            onCanceled: { field.release(); sp.call("stripEnd", []) }
        }
    }
    // what the strip does for this track (the ENGINE group's STRIP mode) + humanize
    Column {
        anchors.horizontalCenter: parent.horizontalCenter; y: slot.y + slot.height + 8 * Theme.u; spacing: 6 * Theme.u; width: parent.width - 16 * Theme.u
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: "STRIP MODE"; color: Theme.inkSoft; font.family: Theme.narrow; font.bold: true; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
        Choice { objectName: "stripMode"; width: parent.width; height: 30 * Theme.u; fontSize: 11 * Theme.u; cream: true; model: dk.stripOptions || []; current: dk.stripIndex || 0
            onPicked: (i) => sp.call("deskStripMode", [i]) }
        Text { visible: st.strip && st.strip.target !== undefined; anchors.horizontalCenter: parent.horizontalCenter; text: "→ TRACK " + (((st.strip && st.strip.target) || 0) + 1); color: Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 10 * Theme.u }
        Knob { anchors.horizontalCenter: parent.horizontalCenter; dial: 32 * Theme.u; tint: Theme.brassLo; value: dk.humanize / 100; defaultValue: 0
            label: "HUMANIZE"; readout: dk.humanize === 0 ? "OFF" : dk.humanize + "%"; showLabels: true; labelColor: Theme.inkSoft; readoutColor: Theme.ink
            onMoved: (v) => sp.call("deskHumanize", [Math.round(v * 100)]) }
    }
}
