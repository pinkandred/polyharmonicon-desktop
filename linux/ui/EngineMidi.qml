import QtQuick

// MIDI OUT engine: this track sends its notes to a MIDI port instead of sounding internally.
Item {
    id: em
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    Card { painted: true; accent: Theme.enamelCoral; title: "MIDI OUT  ·  ROUTING"; anchors.fill: parent
        KnobRow { lightFace: true; x: 24 * Theme.u; y: Math.max(0, (parent.height - height) / 2); pg: em.pg; page: "MIDI"; slots: [0, 1, 2, 3, 4]; tint: Theme.track[5]; dial: 130 * Theme.u; armed: em.armed; cellW: (parent.width - 48 * Theme.u) / 5; onCall: (n, a) => em.call(n, a) }
    }
}
