import QtQuick

// GRANULAR engine (and the TEXTURE track): the source waveform and read position, the grain cloud, and the pages
// TEXTURE · SHAPE · SRC · ADSR · SAMPLE laid out as modules. Every knob is a real slot of those pages.
Item {
    id: eg
    property var st
    property var dk: st.desk
    property var pg
    property var ei
    property bool armed: false
    signal call(string name, var args)
    readonly property real gap: 8 * Theme.u
    function v(page, i) { return pg && pg[page] && pg[page].knobs.length > i ? pg[page].knobs[i].value : 0 }
    readonly property bool synth: pg && pg.ADSR !== undefined
    readonly property bool q: ei.granVoice === 1

    Card { painted: true; accent: Theme.enamelCoral; id: src; title: "SAMPLE"; x: 0; y: 0; width: parent.width * (eg.q ? 0.36 : 0.55); height: (parent.height - eg.gap) * 0.46
        SampleWave { id: wf; x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u - 46 * Theme.u
            wave: ei.wave || []; trim: ei.trim || [0, 1]; pos: ei.granPos || 0; tint: Theme.track[4]; region: Theme.track[1]
            onScrub: (f) => eg.call("deskGranScrub", [f]) }
        Row { x: 8 * Theme.u; y: wf.height + 6 * Theme.u; spacing: 6 * Theme.u
            KeyButton { objectName: "sampleLoad"; width: 74 * Theme.u; height: 26 * Theme.u; dark: true; text: ei.hasSample ? "REPLACE" : "LOAD"; fontSize: 10 * Theme.u; onClicked: eg.call("soundBtn", ["load"]) }
            KeyButton { width: 60 * Theme.u; height: 26 * Theme.u; dark: true; text: "● REC"; fontSize: 10 * Theme.u; onClicked: eg.call("soundBtn", ["rec"]) }
            KeyButton { width: 60 * Theme.u; height: 26 * Theme.u; dark: true; text: "▶ AUD"; fontSize: 10 * Theme.u; onClicked: eg.call("soundBtn", ["aud"]) }
            KeyButton { objectName: "sampleClear"; visible: ei.hasSample; width: 66 * Theme.u; height: 26 * Theme.u; dark: true; text: "✕ CLEAR"; fontSize: 10 * Theme.u; onClicked: eg.call("soundBtn", ["clear"]) }
            Text { anchors.verticalCenter: parent.verticalCenter; text: ei.sampleName ? ei.sampleName + "  ·  " + (ei.sampleSeconds || 0).toFixed(2) + " s" : "no sample assigned"; color: Theme.screenDim; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u; leftPadding: 8 * Theme.u }
        }
    }
    Card { painted: true; accent: Theme.enamelSage; id: cloud; visible: !eg.q; title: "GRAIN CLOUD"; x: src.width + eg.gap; y: 0; width: parent.width - x; height: src.height
        GrainCloud { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u - 66 * Theme.u
            position: ei.granPos || 0.5; size: eg.v("TEXTURE", 0); density: eg.v("TEXTURE", 1); spray: eg.v("TEXTURE", 2); jitter: eg.v("TEXTURE", 3); pitch: eg.v("TEXTURE", 4) }
        KnobRow { lightFace: true; x: 6 * Theme.u; y: parent.height - 34 * Theme.u - 62 * Theme.u; pg: eg.pg; page: "TEXTURE"; slots: [0, 1, 2, 3, 4]; tint: Theme.track[3]; dial: 28 * Theme.u; armed: eg.armed
            cellW: (parent.width - 12 * Theme.u) / 5; onCall: (n, a) => eg.call(n, a) }
    }
    // playback + shape
    Card { painted: true; accent: Theme.enamelBlue; visible: !eg.q; title: "GRAIN PLAYBACK"; x: 0; y: src.height + eg.gap; width: (parent.width - 2 * eg.gap) * 0.30; height: (parent.height - src.height - eg.gap)
        KnobRow { lightFace: true; x: 6 * Theme.u; y: 6 * Theme.u; pg: eg.pg; page: "TEXTURE"; slots: [5, 6, 7]; tint: Theme.track[1]; dial: 46 * Theme.u; armed: eg.armed; cellW: (parent.width - 12 * Theme.u) / 3; onCall: (n, a) => eg.call(n, a) }
        KnobRow { lightFace: true; x: 6 * Theme.u; y: 98 * Theme.u; pg: eg.pg; page: "SHAPE"; slots: eg.synth ? [4, 5, 7] : [4]; tint: Theme.track[1]; dial: 46 * Theme.u; armed: eg.armed; cellW: (parent.width - 12 * Theme.u) / 3; onCall: (n, a) => eg.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelOchre; visible: !eg.q; title: "SHAPE"; x: (parent.width - 2 * eg.gap) * 0.30 + eg.gap; y: src.height + eg.gap; width: (parent.width - 2 * eg.gap) * 0.34; height: (parent.height - src.height - eg.gap)
        KnobRow { lightFace: true; x: 6 * Theme.u; y: 6 * Theme.u; pg: eg.pg; page: "SHAPE"; slots: [0, 1, 2, 3]; tint: Theme.track[5]; dial: 46 * Theme.u; armed: eg.armed; cellW: (parent.width - 12 * Theme.u) / 4; onCall: (n, a) => eg.call(n, a) }
    }
    Card { painted: true; accent: Theme.enamelLilac; visible: !eg.q; title: eg.synth ? "VOICE ENVELOPE" : "SOURCE"; x: (parent.width - 2 * eg.gap) * 0.64 + 2 * eg.gap; y: src.height + eg.gap; width: parent.width - x; height: (parent.height - src.height - eg.gap)
        EnvCurve { visible: eg.synth; x: 8 * Theme.u; width: parent.width * 0.42; height: parent.height - 34 * Theme.u; line: Theme.track[2]
            a: eg.v("ADSR", 0); d: eg.v("ADSR", 1); s: eg.v("ADSR", 2); r: eg.v("ADSR", 3) }
        KnobRow { lightFace: true; visible: eg.synth; x: parent.width * 0.44; y: 4 * Theme.u; pg: eg.pg; page: "ADSR"; slots: [0, 1, 2, 3]; tint: Theme.track[2]; dial: 24 * Theme.u; armed: eg.armed; cellW: (parent.width * 0.56 - 6 * Theme.u) / 4; onCall: (n, a) => eg.call(n, a) }
        KnobRow { lightFace: true; y: eg.synth ? 70 * Theme.u : 6 * Theme.u; x: 6 * Theme.u; pg: eg.pg; page: "SRC"; slots: [0, 1, 2]; tint: Theme.track[3]; dial: 28 * Theme.u; armed: eg.armed; cellW: (parent.width - 12 * Theme.u) / 3; onCall: (n, a) => eg.call(n, a) }
    }

    // ================= QUANTA voice: the same 16 knobs, grouped by what they do to the music =================
    // The grain field draws the statistics of the settings: where the playhead is and how far it is blurred, how dense and how long
    // the grains are, and how orderly (CHAOS) — DENS at its top turns the clock over to the keyboard.
    Card { painted: true; accent: Theme.enamelBlue; visible: eg.q; id: qfield; title: "GRAIN FIELD"; x: src.width + eg.gap; y: 0; width: (parent.width - x) * 0.50 - eg.gap / 2; height: src.height
        GrainCloud { x: 8 * Theme.u; width: parent.width - 16 * Theme.u; height: parent.height - 34 * Theme.u
            position: ei.granPos || 0.5; size: eg.v("TEXTURE", 4); density: Math.min(100, (eg.v("TEXTURE", 3)) * 1.05); spray: eg.v("TEXTURE", 2); jitter: eg.v("TEXTURE", 6); pitch: Math.abs(eg.v("TEXTURE", 5) - 50) * 2 }
    }
    Card { painted: true; accent: Theme.enamelSage; visible: eg.q; title: "VOICE ENVELOPE  ·  SOURCE"; x: qfield.x + qfield.width + eg.gap; y: 0; width: parent.width - x; height: src.height
        EnvCurve { x: 8 * Theme.u; width: parent.width * 0.36; height: parent.height - 34 * Theme.u; line: Theme.track[2]
            a: eg.v("ADSR", 0); d: eg.v("ADSR", 1); s: eg.v("ADSR", 2); r: eg.v("ADSR", 3) }
        KnobRow { lightFace: true; x: parent.width * 0.40; y: 2 * Theme.u; pg: eg.pg; page: "ADSR"; slots: [0, 1]; tint: Theme.track[2]; dial: 30 * Theme.u; armed: eg.armed; cellW: (parent.width * 0.58) / 2; onCall: (n, a) => eg.call(n, a) }
        KnobRow { lightFace: true; x: parent.width * 0.40; y: 62 * Theme.u; pg: eg.pg; page: "ADSR"; slots: [2, 3]; tint: Theme.track[2]; dial: 30 * Theme.u; armed: eg.armed; cellW: (parent.width * 0.58) / 2; onCall: (n, a) => eg.call(n, a) }
        KnobRow { lightFace: true; x: parent.width * 0.40; y: 126 * Theme.u; pg: eg.pg; page: "SRC"; slots: [0, 1, 2]; tint: Theme.track[3]; dial: 30 * Theme.u; armed: eg.armed; cellW: (parent.width * 0.58) / 3; onCall: (n, a) => eg.call(n, a) }
    }
    readonly property real bw: parent.width - 3 * gap
    readonly property real by: src.height + gap
    readonly property real bh: parent.height - src.height - gap
    // quanta lower row: knobs in a two/three-across grid, as large as each card allows, centred in the card
    component QRows: Column {
        id: qr
        property var rows: []            // [[page, slot, tint], ...] per row
        property int across: 2
        property color tint: Theme.brass
        x: 6 * Theme.u; width: parent.width - 12 * Theme.u; y: Math.max(0, (parent.height - height) / 2); spacing: 4 * Theme.u
        Repeater { model: qr.rows
            Row { anchors.horizontalCenter: parent.horizontalCenter   // short last rows stay centred
                Repeater { model: modelData
                    KnobRow { lightFace: true; pg: eg.pg; page: modelData[0]; slots: [modelData[1]]; tint: qr.tint
                        dial: Math.min(84 * Theme.u, (qr.width / qr.across - 4 * Theme.u) / 1.18); armed: eg.armed; cellW: qr.width / qr.across; onCall: (n, a) => eg.call(n, a) } } } }
    }
    Card { painted: true; accent: Theme.enamelBlue; visible: eg.q; id: qWhere; title: "TIME & PLACE"; x: 0; y: eg.by; width: eg.bw * 3 / 16; height: eg.bh
        QRows { tint: Theme.track[4]; across: 2; rows: [[["TEXTURE", 0], ["TEXTURE", 1]], [["TEXTURE", 2]]] }
    }
    Card { painted: true; accent: Theme.enamelOchre; visible: eg.q; id: qGrains; title: "GRAINS"; x: qWhere.width + eg.gap; y: eg.by; width: eg.bw * 4 / 16; height: eg.bh
        QRows { tint: Theme.track[3]; across: 2; rows: [[["TEXTURE", 3], ["TEXTURE", 4]], [["TEXTURE", 6], ["SHAPE", 2]]] }
    }
    Card { painted: true; accent: Theme.enamelLilac; visible: eg.q; id: qPitch; title: "PITCH & TIMBRE"; x: qGrains.x + qGrains.width + eg.gap; y: eg.by; width: eg.bw * 4 / 16; height: eg.bh
        QRows { tint: Theme.track[1]; across: 2; rows: [[["TEXTURE", 5], ["TEXTURE", 7]], [["SHAPE", 3], ["SHAPE", 1]]] }
    }
    Card { painted: true; accent: Theme.enamelOchre; visible: eg.q; title: "PLAYING"; x: qPitch.x + qPitch.width + eg.gap; y: eg.by; width: parent.width - x; height: eg.bh
        QRows { tint: Theme.track[5]; across: 3; rows: [[["SHAPE", 4], ["SHAPE", 5], ["SHAPE", 0]], [["SHAPE", 6], ["SHAPE", 7]]] }
    }
}
