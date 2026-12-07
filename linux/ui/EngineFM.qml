import QtQuick

// FM engine (LFM, four operators): the algorithm drawn as its real routing, operator/colour controls, filter,
// both envelopes, and the modulation matrix. Slots are the SOUND pages OPS · FILT · MOD · ADSR · MATRIX · MX2.
Item {
    id: ef
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    readonly property real gap: 8 * Theme.u
    function v(page, i) { return pg && pg[page] && pg[page].knobs.length > i ? pg[page].knobs[i].value : 0 }

    Card { painted: true; accent: Theme.enamelCoral; id: ops; title: "OPERATORS"; x: 0; y: 0; width: parent.width * 0.60; height: (parent.height - ef.gap) * 0.44
        FmDiagram { x: 8 * Theme.u; width: parent.width * 0.36; height: parent.height - 34 * Theme.u; algo: ei.fmAlgo || ({ name: "", masks: [0, 0, 0, 0], fb: 3, x: 1, y: 2 }); fdbk: ef.v("OPS", 4) }
        KnobRow { lightFace: true; x: parent.width * 0.38; y: 4 * Theme.u; pg: ef.pg; page: "OPS"; slots: [0, 1, 2, 3]; tint: Theme.track[2]; dial: 56 * Theme.u; armed: ef.armed; cellW: (parent.width * 0.62 - 8 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
        KnobRow { lightFace: true; x: parent.width * 0.38; y: 4 * Theme.u + 100 * Theme.u; pg: ef.pg; page: "OPS"; slots: [4, 5, 6, 7]; tint: Theme.track[2]; dial: 56 * Theme.u; armed: ef.armed; cellW: (parent.width * 0.62 - 8 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelSage; id: flt; title: "FILTER  ·  VOICE"; x: ops.width + ef.gap; y: 0; width: parent.width - x; height: ops.height
        FilterCurve { x: 8 * Theme.u; width: parent.width * 0.34; height: parent.height - 34 * Theme.u; cutoff: ef.v("FILT", 0); res: ef.v("FILT", 1); line: Theme.track[4] }
        KnobRow { lightFace: true; x: parent.width * 0.36; y: 4 * Theme.u; pg: ef.pg; page: "FILT"; slots: [0, 1, 2, 3]; tint: Theme.track[4]; dial: 44 * Theme.u; armed: ef.armed; cellW: (parent.width * 0.64 - 6 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
        KnobRow { lightFace: true; x: parent.width * 0.36; y: 4 * Theme.u + 90 * Theme.u; pg: ef.pg; page: "FILT"; slots: [4, 5, 6, 7]; tint: Theme.track[4]; dial: 44 * Theme.u; armed: ef.armed; cellW: (parent.width * 0.64 - 6 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
    }
    Repeater {
        model: 2
        Card { painted: true; accent: index === 0 ? Theme.enamelBlue : Theme.enamelSage;
            readonly property int base: index * 4
            title: index === 0 ? "AMP ENVELOPE  ·  CARRIER" : "MOD ENVELOPE  ·  MODULATORS"
            x: index * ((ef.width * 0.60 - ef.gap) / 2 + ef.gap); y: ops.height + ef.gap
            width: (ef.width * 0.60 - ef.gap) / 2; height: (ef.height - ops.height - ef.gap) * 0.5 - ef.gap / 2
            EnvCurve { x: 8 * Theme.u; width: parent.width * 0.36; height: parent.height - 34 * Theme.u; line: Theme.track[index === 0 ? 4 : 2]
                a: ef.v("ADSR", base); d: ef.v("ADSR", base + 1); s: ef.v("ADSR", base + 2); r: ef.v("ADSR", base + 3) }
            KnobRow { lightFace: true; x: parent.width * 0.38; y: 4 * Theme.u; pg: ef.pg; page: "ADSR"; slots: [base, base + 1, base + 2, base + 3]; tint: Theme.track[index === 0 ? 4 : 2]; dial: 32 * Theme.u; armed: ef.armed; cellW: (parent.width * 0.62 - 6 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
        }
    }
    Card { painted: true; accent: Theme.enamelOchre; title: "OPERATOR LEVELS  ·  STRIKE  ·  TOUCH"; x: 0; y: ops.height + ef.gap + (ef.height - ops.height - ef.gap) * 0.5 + ef.gap / 2; width: ef.width * 0.60; height: ef.height - y
        KnobRow { lightFace: true; x: 12 * Theme.u; y: Math.max(0, (parent.height - height) / 2 - 12 * Theme.u); pg: ef.pg; page: "MOD"; slots: [4, 5, 6, 7]; tint: Theme.track[2]; dial: 58 * Theme.u; armed: ef.armed; cellW: (parent.width - 24 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelLilac; title: "MODULATION MATRIX"; x: ef.width * 0.60 + ef.gap; y: ops.height + ef.gap; width: ef.width - x; height: ef.height - y
        Column { x: 8 * Theme.u; y: Math.max(0, (parent.height - height) / 2); spacing: 6 * Theme.u
            Repeater { model: [["MATRIX", 0], ["MATRIX", 4], ["MX2", 0], ["MX2", 4]]
                KnobRow { lightFace: true; pg: ef.pg; page: modelData[0]; slots: [modelData[1], modelData[1] + 1, modelData[1] + 2, modelData[1] + 3]; tint: Theme.track[6]; dial: 34 * Theme.u; armed: ef.armed
                    cellW: (ef.width * 0.40 - 24 * Theme.u) / 4; onCall: (n, a) => ef.call(n, a) } }
        }
    }
}
