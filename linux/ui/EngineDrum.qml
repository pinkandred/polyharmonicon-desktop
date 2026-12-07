import QtQuick

// DRUM track: sixteen voices, each its own synth voice or sample. Pick a pad, shape it.
Item {
    id: ed
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    readonly property var pads: dk.perf.pads || []
    readonly property var padSel: pads.filter(function (p) { return p.sel })[0]
    readonly property real gap: 8 * Theme.u
    Card { painted: true; accent: Theme.enamelCoral; id: kit; title: "KIT  ·  16 VOICES"; x: 0; y: 0; width: parent.width * 0.5; height: parent.height
        Item { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u
            readonly property real g: 6 * Theme.u
            readonly property real pw: (width - 3 * g) / 4
            readonly property real ph: (height - 3 * g) / 4
            Repeater { model: 16
                PadTile { readonly property var info: ed.pads.length > index ? ed.pads[index] : ({ name: "", sel: false })
                    x: (index % 4) * (parent.pw + parent.g); y: Math.floor(index / 4) * (parent.ph + parent.g); width: parent.pw; height: parent.ph
                    tint: Theme.lane(index); label: info.name; sub: (index + 1) + ""; labelSize: 11.5 * Theme.u; accent: info.sel
                    onDown: ed.call("drumPad", [index]) } }
        }
    }
    Card { painted: true; accent: Theme.enamelSage; title: ed.padSel ? "VOICE  ·  " + ed.padSel.name : "VOICE"; x: kit.width + ed.gap; y: 0; width: parent.width - x; height: parent.height * 0.62
        // decay picture
        EnvCurve { x: 8 * Theme.u; width: parent.width * 0.38; height: parent.height - 34 * Theme.u; line: ed.padSel ? Theme.lane(ed.padSel.slot) : Theme.brass
            a: 1; d: pg.DRUM ? pg.DRUM.knobs[1].value : 40; s: 0; r: 5 }
        KnobRow { lightFace: true; x: parent.width * 0.40; y: 10 * Theme.u; pg: ed.pg; page: "DRUM"; slots: [0, 1]; tint: ed.padSel ? Theme.lane(ed.padSel.slot) : Theme.brass; dial: 60 * Theme.u; armed: ed.armed; cellW: (parent.width * 0.60 - 8 * Theme.u) / 2; onCall: (n, a) => ed.call(n, a) }
        KnobRow { lightFace: true; x: parent.width * 0.40; y: 10 * Theme.u + 112 * Theme.u; pg: ed.pg; page: "DRUM"; slots: [2, 3]; tint: ed.padSel ? Theme.lane(ed.padSel.slot) : Theme.brass; dial: 60 * Theme.u; armed: ed.armed; cellW: (parent.width * 0.60 - 8 * Theme.u) / 2; onCall: (n, a) => ed.call(n, a) }
        KnobRow { lightFace: true; visible: pg.SAMPLE !== undefined; x: 8 * Theme.u; y: 10 * Theme.u; pg: ed.pg; page: "SAMPLE"; slots: [0, 1, 2, 3]; tint: Theme.track[1]; dial: 36 * Theme.u; armed: ed.armed; cellW: 80 * Theme.u; onCall: (n, a) => ed.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelBlue; title: "SAMPLES"; x: kit.width + ed.gap; y: parent.height * 0.62 + ed.gap; width: parent.width - x; height: parent.height - y
        SampleWave { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u - 34 * Theme.u; interactive: false; wave: ei.wave || []; trim: ei.trim || [0, 1] }
        Row { x: 8 * Theme.u; y: parent.height - 32 * Theme.u; spacing: 6 * Theme.u
            KeyButton { width: 84 * Theme.u; height: 26 * Theme.u; dark: true; text: ei.hasSample ? "REPLACE" : "LOAD"; fontSize: 10 * Theme.u; onClicked: ed.call("soundBtn", ["load"]) }
            KeyButton { width: 64 * Theme.u; height: 26 * Theme.u; dark: true; text: "● REC"; fontSize: 10 * Theme.u; onClicked: ed.call("soundBtn", ["rec"]) }
            KeyButton { width: 64 * Theme.u; height: 26 * Theme.u; dark: true; text: "▶ AUD"; fontSize: 10 * Theme.u; onClicked: ed.call("soundBtn", ["aud"]) }
            KeyButton { objectName: "padClear"; visible: ei.hasSample; width: 70 * Theme.u; height: 26 * Theme.u; dark: true; text: "✕ CLEAR"; fontSize: 10 * Theme.u; onClicked: ed.call("soundBtn", ["clear"]) }
        }
    }
}
