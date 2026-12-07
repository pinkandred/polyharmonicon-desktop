import QtQuick

// The screen: status strip on top, group content on the left, the eight encoder read-outs on the right.
Rectangle {
    id: screen
    property var st: ({})
    property real u: 8
    signal act(string name, var args)
    radius: u
    gradient: Gradient { orientation: Gradient.Vertical
        GradientStop { position: 0; color: "#163D3D" }
        GradientStop { position: 1; color: "#0D2C2E" } }
    border.color: "#E6000000"; border.width: u * 0.8
    Rectangle { anchors.fill: parent; anchors.margins: u * 0.8; radius: u * 0.85; color: "transparent"
        border.color: Theme.alpha(Theme.screenDim, 0.75); border.width: 0.8 }
    readonly property color tc: st.trackColor || "#C78080"
    readonly property var disp: st.display || ({ "tags": [], "zone": { "kind": "info" } })
    readonly property var zone: disp.zone || ({ "kind": "info" })

    function tagColor(kind) {
        switch (kind) {
        case "track": return tc
        case "accent": return Theme.accent
        case "warn": return Theme.warning
        case "chrom": return "#28656A"
        default: return Theme.screenDim
        }
    }

    Item {
        anchors.fill: parent
        anchors.leftMargin: u * 2.8; anchors.rightMargin: u * 2.1; anchors.topMargin: u * 1.8; anchors.bottomMargin: u * 1.8

        // ---- status strip ----
        Row {
            id: tags
            spacing: u * 0.55
            Repeater {
                model: disp.tags
                Rectangle {
                    property bool trk: modelData.text.indexOf("TRK ") === 0
                    height: tagText.implicitHeight + u * 0.4; width: tagText.implicitWidth + u * 1.1
                    radius: u * 0.4; color: trk ? Theme.pink : "transparent"
                    border.color: Theme.alpha(screen.tagColor(modelData.kind), 0.7); border.width: u * 0.1
                    Text { id: tagText; anchors.centerIn: parent; text: modelData.text
                        color: trk ? Theme.ink : screen.tagColor(modelData.kind)
                        font.family: Theme.mono; font.pixelSize: Math.max(7, u * 1.18); font.weight: Font.DemiBold }
                }
            }
        }
        Row {
            anchors.right: parent.right; anchors.top: parent.top
            spacing: u * 0.55
            Repeater {
                model: [ (st.key || "") + " " + (st.scale || ""), (st.bpm || 0) + "BPM", (st.steps || 0) + "ST" ]
                Rectangle {
                    height: t2.implicitHeight + u * 0.4; width: t2.implicitWidth + u * 1.1
                    radius: u * 0.4; color: "transparent"
                    border.color: Theme.alpha(Theme.screenDim, 0.7); border.width: u * 0.1
                    Text { id: t2; anchors.centerIn: parent; text: modelData; color: Theme.screenDim
                        font.family: Theme.mono; font.pixelSize: Math.max(7, u * 1.18); font.weight: Font.DemiBold }
                }
            }
        }

        // ---- left zone ----
        Item {
            id: leftZone
            anchors.left: parent.left; anchors.top: tags.bottom; anchors.topMargin: u * 0.7
            anchors.bottom: parent.bottom; anchors.right: gridBox.left; anchors.rightMargin: u * 1.2

            // SEQ home / default info
            Column {
                visible: zone.kind === "info"
                spacing: u * 0.2
                Row {
                    spacing: u
                    Text { text: "BPM:"; color: Theme.screenInk; width: u * 8
                        font.family: Theme.mono; font.pixelSize: Math.max(10, u * 1.4); font.weight: Font.DemiBold; anchors.baseline: bpmT.baseline }
                    Text { id: bpmT; text: "" + (st.bpm || 0); color: Theme.screenInk
                        font.family: Theme.mono; font.pixelSize: Math.max(14, u * 4); font.bold: true }
                }
                Row {
                    visible: (st.overlay && st.overlay.label !== "")
                    spacing: u
                    Text { text: st.overlay ? st.overlay.label : ""; color: screen.tc; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(10, u * 1.6) }
                    Text { text: st.overlay ? st.overlay.value : ""; color: screen.tc; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(10, u * 1.6) }
                }
                Text {
                    visible: !(st.overlay && st.overlay.label !== "") && zone.lines !== undefined
                    text: zone.lines ? ("STEPS:  " + zone.lines[0][1]) : ""
                    color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(10, u * 1.6)
                }
                Text {
                    visible: zone.chord !== undefined
                    text: zone.chord ? ("CHORD:  " + zone.chord) : ""
                    color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(8, u * 1.2)
                }
            }

            // ENGINE: track type + voice engine (encoders 1 and 2 — the chips below do the same, for discoverability)
            Column {
                visible: zone.kind === "engine"; spacing: u * 0.5
                Text { text: "TRACK " + ((st.track || 0) + 1) + " · VOICE"; color: Theme.accent; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(8, u * 1.4) }
                Text { text: "TYPE   (encoder 1)"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.85) }
                Row { spacing: u * 0.4
                    Repeater { model: (zone.types || []).length
                        Rectangle { readonly property var modelData: (zone.types || [])[index] || ({ "sel": false, "label": "", "value": 0 })
                            width: tl.implicitWidth + u * 1.6; height: u * 2.6; radius: u * 0.4
                            color: modelData.sel ? screen.tc : "transparent"; border.color: Theme.alpha(screen.tc, 0.7)
                            Text { id: tl; anchors.centerIn: parent; text: modelData.label; color: modelData.sel ? Theme.screenInk : screen.tc
                                font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.85) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("encoder", [0, modelData.value]) } } }
                }
                Text { visible: zone.engines !== undefined; text: "ENGINE   (encoder 2 — or click)"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.85) }
                Row { visible: zone.engines !== undefined; spacing: u * 0.4
                    Repeater { model: (zone.engines || []).length
                        Rectangle { readonly property var modelData: (zone.engines || [])[index] || ({ "sel": false, "label": "", "value": 0 })
                            width: el.implicitWidth + u * 1.6; height: u * 2.6; radius: u * 0.4
                            color: modelData.sel ? screen.tc : "transparent"; border.color: Theme.alpha(screen.tc, 0.7)
                            Text { id: el; anchors.centerIn: parent; text: modelData.label; color: modelData.sel ? Theme.screenInk : screen.tc
                                font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.85) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("encoder", [1, modelData.value]) } } }
                }
                Text { text: "OTHER ENCODERS: CHROMATIC · FOLLOW · STRIP · VOICE · GATE · STRUM  (drag up/down)"; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: Math.max(5, u * 0.7) }
            }

            // STEP p-lock banner
            Column {
                visible: zone.kind === "step"; spacing: u * 0.5
                Text { text: zone.title || ""; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: Math.max(7, u * 1.15); font.weight: Font.DemiBold }
                Text { text: zone.text || ""; color: screen.tc; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(10, u * 1.7) }
                Text { text: zone.hint || ""; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.78) }
            }

            // SOUND
            Column {
                visible: zone.kind === "sound"; spacing: u * 0.4; width: parent.width
                Row { spacing: u
                    Text { text: "TRACK " + ((st.track || 0) + 1); color: Theme.accent; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(9, u * 1.4) }
                    Text { text: zone.label || ""; color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(9, u * 1.4) }
                }
                // drum / kit pad selector
                Grid {
                    visible: zone.pads !== undefined; columns: zone.pads && zone.pads.length > 8 ? 4 : 8
                    Repeater { model: (zone.pads || []).length
                        Rectangle {
 readonly property var modelData: (zone.pads || [])[index]

                            width: (zone.pads.length > 8 ? (leftZone.width * 0.85) / 4 : u * 2.4); height: u * 2.4
                            color: modelData.sel ? screen.tc : Theme.alpha(Theme.screenPanel, modelData.filled ? 0.9 : 0.6)
                            Text { anchors.centerIn: parent; text: modelData.name; elide: Text.ElideRight; width: parent.width - 4; horizontalAlignment: Text.AlignHCenter
                                color: modelData.sel ? Theme.screenInk : screen.tc; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.6) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("drumPad", [index]) }
                        }
                    }
                }
                Text { visible: zone.pads !== undefined && zone.engine !== 2; text: "TAP A PAD TO EDIT / AUDITION"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.7) }
                // oscilloscope
                Column { visible: zone.scope !== undefined; spacing: u * 0.1
                    Text { text: "OSCILLOSCOPE"; color: Theme.screenDim; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.65) }
                    Canvas { id: scopeC; width: u * 12; height: u * 2.8
                        property var pts: zone.scope || []
                        onPtsChanged: requestPaint()
                        onPaint: { var c = getContext("2d"); c.reset(); c.strokeStyle = Qt.rgba(screen.tc.r, screen.tc.g, screen.tc.b, 0.2); c.lineWidth = 0.5
                            c.beginPath(); c.moveTo(0, height / 2); c.lineTo(width, height / 2); c.stroke()
                            if (!pts.length) return
                            c.strokeStyle = screen.tc; c.lineWidth = 1.2; c.beginPath()
                            for (var i = 0; i < pts.length; i++) { var x = i / (pts.length - 1) * width, y = height / 2 - pts[i] * height * 0.45; if (i) c.lineTo(x, y); else c.moveTo(x, y) }
                            c.stroke() } } }
                // ADSR (subtractive / wavetable)
                Column { visible: zone.adsr !== undefined; spacing: u * 0.1
                    Text { text: "ENVELOPE (ADSR)"; color: Theme.screenDim; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.65) }
                    Canvas { id: adsrC; width: u * 12; height: u * 2.8
                        property var a: zone.adsr || [0, 0, 0, 0]
                        onAChanged: requestPaint()
                        onPaint: { var c = getContext("2d"); c.reset(); var A = a[0] / 100, D = a[1] / 100, S = a[2] / 100, R = a[3] / 100
                            var tot = A + D + 0.25 + R + 0.0001, x0 = 0, w = width
                            c.strokeStyle = screen.tc; c.lineWidth = 1.4; c.beginPath(); c.moveTo(0, height)
                            var xa = A / tot * w, xd = xa + D / tot * w, xs = xd + 0.25 / tot * w, xr = xs + R / tot * w
                            c.lineTo(xa, 0); c.lineTo(xd, height * (1 - S)); c.lineTo(xs, height * (1 - S)); c.lineTo(xr, height); c.stroke() } } }
                // FM readout
                Column { visible: zone.fm !== undefined; spacing: u * 0.3
                    Row { spacing: u * 1.5
                        Column { Text { text: "RATIO"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.9) }
                                 Text { text: zone.fm ? zone.fm.ratio : ""; color: screen.tc; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.95) } }
                        Column { Text { text: "DEPTH"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.9) }
                                 Text { text: zone.fm ? zone.fm.depth : ""; color: screen.tc; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.95) } }
                        Text { text: "C " + (zone.fm ? zone.fm.carrier : 0) + "   M " + (zone.fm ? zone.fm.mod : 0); color: Theme.alpha(Theme.screenInk, 0.7); font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.82) }
                    }
                }
                // sampler / granular waveform
                Canvas { visible: zone.wave !== undefined; width: parent.width * 0.9; height: u * 5
                    property var w: zone.wave || []
                    property var trim: zone.trim || [0, 1]
                    onWChanged: requestPaint(); onTrimChanged: requestPaint()
                    onPaint: { var c = getContext("2d"); c.reset(); c.fillStyle = Qt.rgba(screen.tc.r, screen.tc.g, screen.tc.b, 0.85)
                        for (var i = 0; i < w.length; i++) { var x = i / w.length * width, h = Math.max(1, w[i] * height * 0.9); c.fillRect(x, (height - h) / 2, Math.max(1, width / w.length), h) }
                        c.fillStyle = "#66000000"; c.fillRect(0, 0, trim[0] * width, height); c.fillRect(trim[1] * width, 0, width - trim[1] * width, height) } }
                Row { visible: zone.buttons !== undefined; spacing: u * 0.6
                    Repeater { model: (zone.buttons || []).length
                        Rectangle {
 readonly property var modelData: (zone.buttons || [])[index]
 width: sb.implicitWidth + u * 1.2; height: u * 2.6; radius: u * 0.4; color: "transparent"; border.color: Theme.alpha(Theme.pink, 0.8)
                            Text { id: sb; anchors.centerIn: parent; text: modelData.label; color: Theme.pink; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.72) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("soundBtn", [modelData.id]) } } }
                }
                Text { text: "PAGE · " + (zone.page || "") + "   PARAMETERS ON THE ENCODERS →"; color: Theme.screenDim; font.family: Theme.mono; font.pixelSize: Math.max(5, u * 0.8) }
            }

            // FX
            Column {
                visible: zone.kind === "fx"; spacing: u * 0.5
                Row { spacing: u * 0.5
                    Repeater { model: (zone.chain || []).length
                        Rectangle {
 readonly property var modelData: (zone.chain || [])[index]

                            width: u * 7.6; height: u * 3.2; radius: u * 0.4
                            color: modelData.sel ? screen.tc : Theme.alpha(Theme.screenPanel, 0.65)
                            border.color: Theme.alpha(screen.tc, 0.6); border.width: 1
                            Text { anchors.centerIn: parent; text: modelData.type; color: modelData.sel ? Theme.screenInk : screen.tc
                                font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.8) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("fxSlot", [index]) }
                        }
                    }
                }
                Text { text: "SLOT " + (zone.slot || 1) + "  " + (zone.type === "none" ? "— EMPTY —" : (zone.type || "").toUpperCase() + " · " + (zone.mode || ""))
                    color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(8, u * 1.3) }
            }

            // PTRN
            Column {
                visible: zone.kind === "ptrn"; spacing: u * 0.5
                Row { spacing: u * 0.5
                    Repeater {
                        model: 8
                        Rectangle {
                            readonly property var modelData: [["chainToggle", zone.chainView ? "BANK" : "CHAIN"], ["queue", zone.queue ? "● QUEUE" : "QUEUE"],
                                ["bounce", "BOUNCE"], ["cap", "CAP"], ["copy", "COPY"], ["paste", "PASTE"], ["save", "SAVE"], ["load", "LOAD"]][index]
                            width: bt.implicitWidth + u * 1.2; height: u * 2.6; radius: u * 0.4; color: "transparent"
                            border.color: Theme.alpha(Theme.chartreuse, 0.7); border.width: 1
                            Text { id: bt; anchors.centerIn: parent; text: modelData[1]; color: Theme.chartreuse
                                font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.8) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("ptrn", [modelData[0]]) }
                        }
                    }
                }
                Text { visible: zone.bouncing === true; text: "BOUNCING… " + Math.round((zone.bounce || 0) * 100) + "%"
                    color: Theme.chartreuse; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(7, u * 1.15) }
                Grid {
                    visible: zone.bouncing !== true && zone.chainView !== true
                    columns: 8; spacing: u * 0.4
                    Repeater {
                        model: (zone.patterns || []).length
                        Rectangle {
 readonly property var modelData: (zone.patterns || [])[index]

                            width: (leftZone.width - u * 0.4 * 7) / 8; height: u * 4; radius: u * 0.4
                            color: modelData.active ? screen.tc : (modelData.has ? Theme.alpha(screen.tc, 0.22) : Theme.alpha(Theme.screenPanel, 0.55))
                            Text { anchors.centerIn: parent; text: "" + (index + 1)
                                color: modelData.active ? Theme.screenInk : (modelData.has ? screen.tc : Theme.screenDim)
                                font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(7, u * 0.85) }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("pattern", [index]) }
                        }
                    }
                }
                Row {
                    visible: zone.bouncing !== true && zone.chainView === true
                    spacing: u * 0.4
                    Rectangle { width: ct.implicitWidth + u * 1.2; height: u * 3; radius: u * 0.4; color: "transparent"; border.color: screen.tc
                        Text { id: ct; anchors.centerIn: parent; text: "＋ P"; color: screen.tc; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.8) }
                        MouseArea { anchors.fill: parent; onClicked: screen.act("ptrn", ["chainAppend"]) } }
                    Rectangle { width: cc.implicitWidth + u * 1.2; height: u * 3; radius: u * 0.4; color: "transparent"; border.color: Theme.warning
                        Text { id: cc; anchors.centerIn: parent; text: "CLEAR"; color: Theme.warning; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.8) }
                        MouseArea { anchors.fill: parent; onClicked: screen.act("ptrn", ["chainClear"]) } }
                    Repeater { model: (zone.chain || []).length
                        Rectangle {
 readonly property var modelData: (zone.chain || [])[index]
 width: u * 4; height: u * 3; radius: u * 0.4
                            color: index === zone.chainPlaying ? screen.tc : Theme.alpha(screen.tc, 0.18)
                            Text { anchors.centerIn: parent; text: "P" + modelData; color: index === zone.chainPlaying ? Theme.screenInk : screen.tc
                                font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.85) } } }
                }
            }

            // MENU
            Column {
                visible: zone.kind === "menu"; spacing: u * 0.3
                Text { text: "SYSTEM"; color: Theme.accent; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(8, u * 1.3) }
                Grid { columns: 2; columnSpacing: u
                    Repeater { model: (zone.items || []).length
                        Text {
 readonly property var modelData: (zone.items || [])[index]
 text: (modelData.sel ? "▶ " : "  ") + modelData.label; width: (leftZone.width - u) / 2 - 2; elide: Text.ElideRight
                            color: modelData.sel ? screen.tc : Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(7, u * 1.05)
                            MouseArea { anchors.fill: parent; onClicked: screen.act("menuCursor", [index]) } } }
                }
            }

            // SAMPLE BROWSER
            Column {
                visible: zone.kind === "browser"; spacing: u * 0.4; width: parent.width
                Text { text: (zone.title || "") + (zone.pad ? "   PAD " + zone.pad : ""); color: "#E0529C"; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(8, u * 1.4) }
                Text { visible: zone.empty === true; text: "[ NO AUDIO FILES FOUND ]"; color: Theme.screenDim; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(6, u * 0.9) }
                ListView {
                    width: parent.width; height: u * 14; clip: true; spacing: u * 0.3
                    model: zone.kind === "browser" ? (zone.items || []).length : 0
                    currentIndex: { var it = zone.items || []; for (var i = 0; i < it.length; i++) if (it[i].sel) return i; return 0 }
                    onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
                    delegate: Rectangle {
                        readonly property var modelData: (zone.items || [])[index] || ({ "sel": false, "label": "", "desc": "" })
                        width: ListView.view.width; height: u * 2.6; radius: u * 0.4
                        color: modelData.sel ? "#E0529C" : Theme.alpha(Theme.screenPanel, 0.6)
                        Text { anchors.left: parent.left; anchors.leftMargin: u * 0.6; anchors.verticalCenter: parent.verticalCenter
                            text: modelData.label; color: Theme.screenInk; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.95) }
                        Text { anchors.right: parent.right; anchors.rightMargin: u * 0.6; anchors.verticalCenter: parent.verticalCenter
                            text: modelData.desc; color: Theme.alpha(Theme.screenInk, 0.7); font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.8) }
                        MouseArea { anchors.fill: parent; onClicked: screen.act("browserPick", [index]) }
                    }
                }
            }

            // FX PICKER
            Column {
                visible: zone.kind === "fxpicker"; spacing: u * 0.4
                Text { text: zone.title || ""; color: Theme.accent; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(8, u * 1.4) }
                Grid { columns: 3; columnSpacing: u; rowSpacing: u * 0.3
                    Repeater { model: zone.kind === "fxpicker" ? (zone.items || []).length : 0
                        Rectangle { readonly property var modelData: (zone.items || [])[index] || ({ "sel": false, "label": "" });
                            width: (leftZone.width - u * 2) / 3; height: u * 2.2; color: modelData.sel ? screen.tc : "transparent"
                            Text { anchors.verticalCenter: parent.verticalCenter; anchors.left: parent.left; anchors.leftMargin: u * 0.5
                                text: (modelData.sel ? "▶ " : "  ") + modelData.label; color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(7, u * 1.1); elide: Text.ElideRight; width: parent.width - u }
                            MouseArea { anchors.fill: parent; onClicked: screen.act("fxPickerCursor", [index]) } } }
                }
            }

            // MIX
            Row {
                visible: zone.kind === "mix"; spacing: u * 0.7; width: parent.width; height: parent.height
                Repeater { model: zone.kind === "mix" ? (zone.strips || []) : []
                    Rectangle {
                        width: (leftZone.width - u * 0.7 * 7) / 8; height: parent.height; radius: u * 0.6; color: Theme.alpha(Theme.screenPanel, 0.72)
                        Column { anchors.fill: parent; anchors.margins: u * 0.4; spacing: u * 0.3
                            Text { text: "T" + (index + 1); color: Theme.screenInk; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(6, u * 0.8); anchors.horizontalCenter: parent.horizontalCenter }
                            Rectangle { width: parent.width; height: parent.height - u * 5.6; radius: u * 0.35; color: Theme.screenPanel
                                Rectangle { anchors.bottom: parent.bottom; width: parent.width; radius: u * 0.35; height: parent.height * modelData.vol / 100; color: modelData.color; opacity: 0.85 } }
                            Text { text: "" + Math.round(modelData.vol); color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.7); anchors.horizontalCenter: parent.horizontalCenter }
                            Rectangle { width: parent.width; height: u * 1.1; radius: u * 0.25; color: Theme.screenPanel
                                Rectangle { width: u * 0.85; height: width; radius: width / 2; color: modelData.color; y: (parent.height - height) / 2
                                    x: Math.max(0, Math.min(parent.width - width, parent.width * modelData.pan / 100 - width / 2)) } }
                            Row { width: parent.width
                                Text { text: "M"; color: modelData.muted ? Theme.warning : Theme.alpha(Theme.screenDim, 0.45); font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.7); width: parent.width / 3 }
                                Text { text: Math.abs(modelData.pan - 50) < 1 ? "C" : (modelData.pan < 50 ? "L" + Math.round((50 - modelData.pan) / 50 * 99) : "R" + Math.round((modelData.pan - 50) / 50 * 99))
                                    color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: Math.max(5, u * 0.7); width: parent.width / 3; horizontalAlignment: Text.AlignHCenter }
                                Text { text: "S"; color: modelData.solo ? Theme.chartreuse : Theme.alpha(Theme.screenDim, 0.45); font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, u * 0.7); width: parent.width / 3; horizontalAlignment: Text.AlignRight }
                            }
                        }
                    }
                }
            }
        }

        // ---- encoder read-outs ----
        Column {
            id: gridBox
            anchors.right: parent.right; anchors.top: tags.bottom; anchors.topMargin: u * 0.7
            width: u * 21.5
            spacing: u * 0.3
            Text {
                text: st.gridTitle || ""
                color: st.shift ? Theme.accent : (st.gridAccent ? screen.tc : Theme.screenDim)
                font.family: Theme.mono; font.weight: Font.DemiBold; font.pixelSize: Math.max(6, u * 1.05)
                elide: Text.ElideRight; width: parent.width
            }
            Grid {
                columns: 2
                Repeater {
                    model: st.knobs || []
                    Rectangle {
                        width: gridBox.width / 2; height: u * 3.6
                        color: modelData.active ? screen.tc : "transparent"
                        border.color: Theme.alpha(Theme.screenLine, modelData.active ? 0.5 : 0.75); border.width: modelData.active ? 1 : 0.5
                        opacity: modelData.unused ? 0.45 : 1
                        Column {
                            anchors.fill: parent; anchors.margins: u * 0.35; spacing: u * 0.1
                            Text { text: modelData.name; color: modelData.active ? Theme.screenInk : Theme.screenDim
                                font.family: Theme.mono; font.weight: Font.Medium; font.pixelSize: Math.max(6, u * 0.95); elide: Text.ElideRight; width: parent.width }
                            Text { text: modelData.readout === "" ? "—" : modelData.readout; color: Theme.screenInk
                                font.family: Theme.mono; font.weight: Font.DemiBold; font.pixelSize: Math.max(8, u * 1.15); elide: Text.ElideRight; width: parent.width }
                            Rectangle { width: parent.width; height: Math.max(2, u * 0.22); radius: height / 2
                                color: Theme.alpha(modelData.active ? Theme.screenInk : Theme.screenLine, modelData.active ? 0.25 : 0.10)
                                Rectangle { height: parent.height; radius: height / 2
                                    width: parent.width * Math.max(0, Math.min(1, ((modelData.modulated ? modelData.live : modelData.value) || 0) / 100))
                                    color: modelData.active ? Theme.screenInk : screen.tc } }
                        }
                    }
                }
            }
        }
    }
}
