import QtQuick

// SUBTRACTIVE / WAVETABLE engine: two oscillators (each with its filter), their envelopes, the filter envelope,
// and the live output. Every knob is a real slot of the SOUND pages OSC / FILT / ADSR (and WT for wavetable).
Item {
    id: es
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    readonly property bool wt: pg && pg.WT !== undefined
    readonly property real gap: 8 * Theme.u
    readonly property real wtBottomH: 102 * Theme.u
    readonly property real wtBottomY: height - wtBottomH
    readonly property real wtTopH: (height - wtBottomH - 2 * gap) * 0.54
    readonly property var osc: pg && pg.OSC ? pg.OSC.knobs : []
    function val(k, i) { return k.length > i ? k[i].value : 0 }
    function rd(k, i) { return k.length > i ? k[i].readout : "" }

    // -------- oscillators --------
    Card { painted: true; accent: Theme.enamelCoral; id: oscCard; title: "OSCILLATORS"; x: 0; y: 0; width: es.wt ? parent.width * 0.50 : parent.width * 0.60; height: es.wt ? es.wtTopH : (parent.height - es.gap) * 0.56
        Column { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; spacing: 6 * Theme.u
            Repeater { model: 2
                Item {
                    readonly property int base: index * 4
                    width: parent.width; height: (oscCard.body.height - 8 * Theme.u) / 2
                    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha("#000000", 0.18) }
                    Text { x: 8 * Theme.u; y: 6 * Theme.u; text: "OSC " + (index === 0 ? "A" : "B"); color: Theme.track[index === 0 ? 4 : 5]; font.family: Theme.sans; font.bold: true; font.pixelSize: 11 * Theme.u }
                    WaveShape { x: 8 * Theme.u; y: 22 * Theme.u; width: parent.width * 0.26; height: parent.height - 30 * Theme.u
                        name: es.rd(es.osc, base).slice(0, 3).toUpperCase() === "" ? "" : (es.osc.length > base ? es.osc[base].readout : ""); line: Theme.track[index === 0 ? 4 : 5] }
                    FilterCurve { x: parent.width * 0.28; y: 22 * Theme.u; width: parent.width * 0.20; height: parent.height - 30 * Theme.u
                        cutoff: es.val(es.osc, base + 2); res: es.val(es.osc, base + 3); line: Theme.track[index === 0 ? 4 : 5] }
                    KnobRow { lightFace: true; x: parent.width * 0.50; y: Math.max(4 * Theme.u, (parent.height - (dial * 1.18 + 30 * Theme.u)) / 2); pg: es.pg; page: "OSC"; slots: [base, base + 1, base + 2, base + 3]; tint: Theme.track[index === 0 ? 4 : 5]
                        dial: 56 * Theme.u; armed: es.armed; cellW: (parent.width * 0.50 - 8 * Theme.u) / 4; onCall: (n, a) => es.call(n, a) }
                }
            }
        }
    }
    // -------- wavetable (WAVE engine) --------
    Card { painted: true; accent: Theme.enamelSage; id: wtCard; visible: es.wt; title: "WAVETABLES"; x: oscCard.width + es.gap; y: 0; width: parent.width - x; height: oscCard.height
        Item { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 30 * Theme.u
            Row { spacing: 8 * Theme.u; width: parent.width; height: parent.height * 0.52
                Repeater { model: 2
                    Item { width: (parent.width - 8 * Theme.u) / 2; height: parent.height
                        Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha("#000000", 0.18) }
                        WaveShape { anchors.fill: parent; anchors.margins: 4 * Theme.u; line: Theme.track[index === 0 ? 4 : 6]
                            samples: (es.pg && es.pg.WT && ei.wt && ei.wt.length > index && ei.wt[index].length) ? ei.wt[index][Math.min(ei.wt[index].length - 1, Math.round((index === 0 ? es.val(es.pg.WT.knobs, 3) : es.val(es.pg.WT.knobs, 4)) / 100 * (ei.wt[index].length - 1)))] : [] }
                        Text { x: 8 * Theme.u; y: 4 * Theme.u; text: es.pg.WT ? es.pg.WT.knobs[index].readout : ""; color: Theme.screenDim; font.family: Theme.sans; font.pixelSize: 10 * Theme.u }
                    }
                }
            }
            KnobRow { lightFace: true; y: parent.height * 0.55; pg: es.pg; page: "WT"; slots: [0, 1, 2, 3, 4]; tint: Theme.track[6]; dial: 40 * Theme.u; armed: es.armed
                cellW: parent.width / 5; onCall: (n, a) => es.call(n, a) }
        }
    }
    // -------- live output --------
    Card { painted: true; accent: Theme.enamelBlue; id: scopeCard; visible: !es.wt; title: "OUTPUT"; x: oscCard.width + es.gap; y: 0; width: parent.width - x; height: (parent.height - es.gap) * 0.20
        WaveShape { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u; line: Theme.track[3]; samples: ei.scope || [] }
    }
    // -------- filter envelope & velocity --------
    Card { painted: true; accent: Theme.enamelOchre; id: fltCard; title: es.wt ? "FILTER ENV  ·  SCAN  ·  VOICE" : "FILTER ENVELOPE  ·  VELOCITY  ·  VOICE"; x: es.wt ? 0 : oscCard.width + es.gap; y: es.wt ? oscCard.height + es.gap : scopeCard.height + es.gap
        width: es.wt ? parent.width * 0.40 : parent.width - x; height: es.wt ? es.wtBottomY - y - es.gap : oscCard.height - scopeCard.height - es.gap
        EnvCurve { x: 8 * Theme.u; width: es.wt ? parent.width * 0.42 : parent.width * 0.40; height: parent.height - 34 * Theme.u; a: 2; d: es.pg && es.pg.FILT ? es.pg.FILT.knobs[1].value : 50; s: 20; r: 30; line: Theme.track[1] }
        KnobRow { lightFace: true; x: es.wt ? parent.width * 0.44 : parent.width * 0.42; y: 2 * Theme.u; pg: es.pg; page: "FILT"; slots: [0, 1, 2, 3]; tint: Theme.track[1]; dial: es.wt ? 30 * Theme.u : 40 * Theme.u; armed: es.armed
            cellW: (es.wt ? parent.width * 0.55 : parent.width * 0.58 - 6 * Theme.u) / 4; onCall: (n, a) => es.call(n, a) }
        // WAVE voice: SCAN ENV (a note's trip through the table), VEL>SCAN, CHARACTER (liquid <-> stepped), VOICE (FLOW / CLASSIC)
        KnobRow { lightFace: true; visible: es.wt; x: parent.width * 0.44; y: 74 * Theme.u; pg: es.pg; page: "FILT"; slots: [4, 5, 6, 7]; tint: Theme.track[6]; dial: 27 * Theme.u; armed: es.armed
            cellW: parent.width * 0.55 / 4; onCall: (n, a) => es.call(n, a) }
        // SUB voice: DRIVE (mixer level into the ladder), DETUNE (each oscillator's VCO pair), VOICE (ANALOG / CLASSIC)
        KnobRow { lightFace: true; visible: !es.wt; x: parent.width * 0.42; y: 2 * Theme.u + 80 * Theme.u; pg: es.pg; page: "FILT"; slots: [4, 5, 6, 7]; tint: Theme.track[2]; dial: 40 * Theme.u; armed: es.armed
            cellW: (es.wt ? parent.width - 16 * Theme.u : parent.width * 0.58 - 6 * Theme.u) / 4; onCall: (n, a) => es.call(n, a) }
    }
    // -------- amplitude envelopes --------
    Repeater {
        model: 2
        Card { painted: true; accent: index === 0 ? Theme.enamelBlue : Theme.enamelLilac;
            readonly property var adsr: es.pg && es.pg.ADSR ? es.pg.ADSR.knobs : []
            readonly property int base: index * 4
            title: "AMP ENVELOPE  ·  OSC " + (index === 0 ? "A" : "B")
            readonly property real topY: oscCard.height + es.gap
            x: es.wt ? (index === 0 ? es.width * 0.40 + es.gap : es.width * 0.40 + es.gap + (es.width * 0.60 - es.gap) / 2 + es.gap / 2) : index * ((es.width - es.gap) / 2 + es.gap)
            y: topY
            width: es.wt ? (es.width * 0.60 - es.gap) / 2 - es.gap / 2 : (es.width - es.gap) / 2
            height: es.wt ? es.wtBottomY - topY - es.gap : es.height - topY
            EnvCurve { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height * 0.50; line: Theme.track[index === 0 ? 4 : 5]
                a: adsr.length > base ? adsr[base].value : 10; d: adsr.length > base ? adsr[base + 1].value : 40; s: adsr.length > base ? adsr[base + 2].value : 60; r: adsr.length > base ? adsr[base + 3].value : 30 }
            KnobRow { lightFace: true; x: 8 * Theme.u; y: parent.height * 0.54; pg: es.pg; page: "ADSR"; slots: [base, base + 1, base + 2, base + 3]; tint: Theme.track[index === 0 ? 4 : 5]
                dial: 58 * Theme.u; armed: es.armed; cellW: (parent.width - 16 * Theme.u) / 4; onCall: (n, a) => es.call(n, a) }
        }
    }
    // WAVE's three lower instruments keep their own material identity and real parameter paths.
    Card { painted: true; visible: es.wt; accent: "#D7A0BC"; title: "LFO (ENGINE)"; x: 0; y: es.wtBottomY; width: es.width * 0.32; height: es.wtBottomH
        KnobRow { lightFace: true; x: 4 * Theme.u; y: 1 * Theme.u; pg: es.pg; page: "LFO1"; slots: [0, 1, 2, 3]; tint: "#D7A0BC"; dial: 28 * Theme.u; armed: es.armed
            cellW: (parent.width - 8 * Theme.u) / 4; onCall: (n, a) => es.call(n, a) }
    }
    Card { painted: true; visible: es.wt; accent: "#86CEC4"; title: "MOD MATRIX (LOCAL)"; x: es.width * 0.32 + es.gap; y: es.wtBottomY; width: es.width * 0.34 - es.gap; height: es.wtBottomH
        Rectangle { x: 6 * Theme.u; y: 0; width: parent.width - 12 * Theme.u; height: parent.height - 6 * Theme.u; radius: 3 * Theme.u; color: Theme.petrolDeep
            Column { x: 8 * Theme.u; y: 7 * Theme.u; spacing: 2 * Theme.u
                Repeater { model: 3
                    Text { readonly property var src: es.dk.mod && es.dk.mod.length > index ? es.dk.mod[index] : ({ target: "" })
                        text: "LFO " + (index + 1) + "   →   " + (src.target ? src.target.split("-").slice(-2).join(" ").toUpperCase() : "UNASSIGNED")
                        color: src.target ? Theme.screenInk : Theme.screenDim; font.family: Theme.mono; font.pixelSize: 9 * Theme.u } }
            }
        }
    }
    Card { painted: true; visible: es.wt; accent: Theme.enamelCoral; title: "VOICE & GLOBAL"; x: es.width * 0.66 + es.gap; y: es.wtBottomY; width: es.width - x; height: es.wtBottomH
        KnobRow { lightFace: true; x: 4 * Theme.u; y: 1 * Theme.u; pg: es.pg; page: "WT"; slots: [5, 6, 7]; tint: Theme.enamelCoral; dial: 30 * Theme.u; armed: es.armed
            cellW: (parent.width - 8 * Theme.u) / 3; onCall: (n, a) => es.call(n, a) }
    }
}
