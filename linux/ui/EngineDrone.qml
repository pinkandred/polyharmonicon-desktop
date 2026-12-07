import QtQuick

// DRONE engine: five voices held on the sounding chord (FOLLOW) or the track's own notes (KEYS), pure-tuned at
// DETUNE 0 and beating in tempo above it; sympathetic strings, air, and an endless rise when the climb moves.
// In FOLLOW the track's own notes play a two-oscillator LEAD on top (WAVE sine→saw→square, glide, SNARL = sync + FM).
// Slots are the SOUND pages DRONE · SHAPE · PLAY.
Item {
    id: ed
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    readonly property real gap: 8 * Theme.u
    readonly property real rowH: (height - 2 * gap) / 3

    Card { painted: true; accent: Theme.enamelLilac; id: voices; title: "DRONE  ·  VOICES  ·  STRINGS  ·  AIR"; x: 0; y: 0; width: parent.width; height: ed.rowH
        KnobRow { lightFace: true; x: 16 * Theme.u; y: Math.max(0, (parent.height - height) / 2); pg: ed.pg; page: "DRONE"; slots: [0, 1, 2, 3, 4, 5, 6, 7]; tint: Theme.track[ed.st.track]; dial: 54 * Theme.u; armed: ed.armed; cellW: (parent.width - 32 * Theme.u) / 8; onCall: (n, a) => ed.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelSage; id: shape; title: "SHAPE  ·  FILTER  ·  RISE  ·  ENVELOPE"; x: 0; y: voices.height + ed.gap; width: parent.width; height: ed.rowH
        KnobRow { lightFace: true; x: 16 * Theme.u; y: Math.max(0, (parent.height - height) / 2); pg: ed.pg; page: "SHAPE"; slots: [0, 1, 2, 3, 4, 5, 6, 7]; tint: Theme.track[ed.st.track]; dial: 54 * Theme.u; armed: ed.armed; cellW: (parent.width - 32 * Theme.u) / 8; onCall: (n, a) => ed.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelOchre; title: "PLAY  ·  FOLLOW THE CHORD OR PLAY KEYS  ·  LEAD ON TOP"; x: 0; y: shape.y + shape.height + ed.gap; width: parent.width; height: parent.height - y
        KnobRow { lightFace: true; x: 16 * Theme.u; y: Math.max(0, (parent.height - height) / 2); pg: ed.pg; page: "PLAY"; slots: [0, 1, 2, 3, 4, 5, 6]; tint: Theme.track[ed.st.track]; dial: 54 * Theme.u; armed: ed.armed; cellW: (parent.width - 32 * Theme.u) / 8; onCall: (n, a) => ed.call(n, a) }
    }
}
