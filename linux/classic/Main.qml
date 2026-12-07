import QtQuick
import QtQuick.Window
import QtQuick.Dialogs

Window {
    id: win
    visible: true
    width: 1280; height: 960
    minimumWidth: 800; minimumHeight: 600
    title: "Polyharmonicon"
    color: "#171311"

    readonly property var st: panel.state
    function call(n, a) { panel.call(n, a === undefined ? [] : a) }
    readonly property var trackColors: ["#C78080", "#C9965A", "#9BA35F", "#6F9A74", "#3C858A", "#5A7A9E", "#8F6F95", "#A45A52"]

    // keyboard: Shift = SHIFT, Space = play/stop, F1–F8 = tracks, and the letter block plays the pads
    // (1–8 top row · Q–I · A–K · Z–, bottom row), so the instrument is playable without a mouse.
    readonly property var padKeys: ({
        "49": [0,0],"50": [0,1],"51": [0,2],"52": [0,3],"53": [0,4],"54": [0,5],"55": [0,6],"56": [0,7],
        "81": [1,0],"87": [1,1],"69": [1,2],"82": [1,3],"84": [1,4],"89": [1,5],"85": [1,6],"73": [1,7],
        "65": [2,0],"83": [2,1],"68": [2,2],"70": [2,3],"71": [2,4],"72": [2,5],"74": [2,6],"75": [2,7],
        "90": [3,0],"88": [3,1],"67": [3,2],"86": [3,3],"66": [3,4],"78": [3,5],"77": [3,6],"44": [3,7] })
    property var heldKeys: ({})
    Item {
        anchors.fill: parent; focus: true
        Keys.onPressed: (e) => {
            if (e.isAutoRepeat) return
            if (e.key === Qt.Key_Shift) win.call("shift", [true])
            else if (e.key === Qt.Key_Space) win.call("playKey")
            else if (e.key >= Qt.Key_F1 && e.key <= Qt.Key_F8) { win.call("trackDown", [e.key - Qt.Key_F1]); win.call("trackUp", [e.key - Qt.Key_F1]) }
            else if (win.padKeys[e.key] !== undefined && !(e.modifiers & (Qt.ControlModifier | Qt.AltModifier))) {
                var rc = win.padKeys[e.key], row = (st.pads && st.pads.rows) ? st.pads.rows[rc[0]] : null
                var p = row ? row[rc[1]] : null
                if (p && p.act && p.act.length) { win.heldKeys[e.key] = p.act; win.call("padDown", [p.act]) }
            }
        }
        Keys.onReleased: (e) => {
            if (e.isAutoRepeat) return
            if (e.key === Qt.Key_Shift) win.call("shift", [false])
            else if (win.heldKeys[e.key] !== undefined) { win.call("padUp", [win.heldKeys[e.key]]); delete win.heldKeys[e.key] }
        }
    }

    FileDialog {
        id: importDialog
        title: "Import audio"
        nameFilters: ["WAV audio (*.wav *.WAV)", "All files (*)"]
        visible: st.display !== undefined && st.display.importing === true
        onAccepted: win.call("importFile", [selectedFile.toString().replace("file://", "")])
        onRejected: win.call("importCancel")
    }

    Rectangle {
        anchors.fill: parent
        gradient: Gradient { GradientStop { position: 0; color: "#2C2522" } GradientStop { position: 1; color: "#171311" } }
    }

    Item {
        id: device
        width: Math.min(win.width, win.height * 4 / 3); height: width * 3 / 4
        anchors.centerIn: parent
        readonly property real u: Math.min(width, height) / 100

        // ---- chassis ----
        Rectangle {
            anchors.fill: parent; radius: u * 4.1
            gradient: Gradient { orientation: Gradient.Vertical
                GradientStop { position: 0; color: Theme.petrol } GradientStop { position: 0.5; color: Theme.shell } GradientStop { position: 1; color: "#10363A" } }
            border.color: "#CC000000"; border.width: u * 0.35
        }
        Rectangle {
            id: ivory
            anchors.fill: parent; anchors.margins: device.u * 3
            radius: device.u * 2.2
            gradient: Gradient { orientation: Gradient.Vertical
                GradientStop { position: 0; color: Theme.chassisTop } GradientStop { position: 1; color: Theme.chassisMid } }
            border.color: Theme.alpha(Theme.border, 0.55); border.width: 0.9

            readonly property real u: device.u
            component Region: Item {
                required property real l; required property real t; required property real w; required property real h
                x: l * ivory.width; y: t * ivory.height; width: w * ivory.width; height: h * ivory.height
            }

            // ---------- master encoder (volume; SHIFT = tempo) ----------
            Region { l: 0.062; t: 0.018; w: 0.098; h: 0.128
                Dial {
                    id: master
                    anchors.centerIn: parent; width: Math.min(parent.width, parent.height); height: width
                    property real vol: 0.6
                    property real tempo: st.bpm || 128
                    value: st.shift ? (tempo - 40) / 210 * 100 : vol * 100
                    tint: Theme.petrol; u: device.u
                    onMoved: (v) => {
                        if (st.shift) { tempo = 40 + v / 100 * 210; win.call("tempoDrag", [Math.round(tempo)]) }
                        else { vol = v / 100; win.call("master", [vol]) }
                    }
                    onReset: { if (st.shift) { tempo = 128; win.call("tempoDrag", [128]) } else { vol = 0.6; win.call("master", [0.6]) } }
                }
            }
            Region { l: 0.060; t: 0.140; w: 0.104; h: 0.025
                Text { anchors.fill: parent; horizontalAlignment: Text.AlignHCenter; text: "MASTER VOL"; color: Theme.labelDim
                    font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(7, device.u * 0.92); font.letterSpacing: device.u * 0.35 }
            }

            // ---------- transport ----------
            Region { l: 0.025; t: 0.174; w: 0.160; h: 0.070
                Row {
                    anchors.fill: parent; spacing: device.u * 0.8
                    Repeater {
                        model: 4          // fixed count: a data-array model would rebuild the keys on every state change
                        Item {
                            readonly property var modelData: [["ARM", "●", "toggleArm", st.recording], ["REC", "◉", "toggleRecord", st.recording],
                                ["STOP", "■", "stop", false], ["PLAY·⇧TAP", "▶", "playKey", st.playing]][index]
                            width: (parent.width - device.u * 2.4) / 4; height: parent.height
                            Cap {
                                anchors.top: parent.top; anchors.horizontalCenter: parent.horizontalCenter
                                width: Math.min(parent.width, device.u * 4.4); height: device.u * 4.4
                                label: modelData[1]; active: modelData[3]; u: device.u
                                tint: index === 3 ? Theme.pink : Theme.accent
                                fontSize: device.u * 1.6
                                onPressed: win.call(modelData[2])
                            }
                            Text { anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter
                                text: modelData[0]; color: Theme.ink; font.family: Theme.mono; font.weight: Font.DemiBold; font.pixelSize: Math.max(5, device.u * 0.8) }
                        }
                    }
                }
            }

            // ---------- display ----------
            Region { l: 0.201; t: 0.026; w: 0.600; h: 0.236
                Display { anchors.fill: parent; st: win.st; u: device.u; onAct: (n, a) => win.call(n, a) }
            }

            // ---------- utility keys ----------
            Region { l: 0.025; t: 0.274; w: 0.159; h: 0.137
                Grid {
                    anchors.fill: parent; columns: 2; spacing: device.u
                    Repeater {
                        model: (st.util || []).length
                        Cap {
                            readonly property var modelData: st.util[index]
                            width: (parent.width - device.u) / 2; height: (parent.height - device.u) / 2
                            u: device.u; radius: 8
                            label: modelData.glyph; legend: modelData.label
                            active: modelData.lit; tint: Theme.accent; fontSize: device.u * 1.7
                            onPressed: win.call("util", [modelData.action])
                        }
                    }
                }
            }

            // ---------- touch strip ----------
            Region { l: 0.027; t: 0.435; w: 0.047; h: 0.510
                Strip { anchors.fill: parent; info: st.strip || ({}); u: device.u
                    onTouch: (f, began) => win.call("stripTouch", [f, began])
                    onEnd: win.call("stripEnd") }
            }

            // ---------- track rail ----------
            Region { l: 0.115; t: 0.435; w: 0.044; h: 0.495
                Column {
                    anchors.fill: parent
                    Repeater {
                        model: 8
                        Item {
                            width: parent.width; height: parent.height / 8
                            readonly property var tr: (st.tracks || [])[index] || ({})
                            Cap {
                                anchors.centerIn: parent; width: parent.width; height: Math.min(parent.height * 0.85, device.u * 4.6)
                                u: device.u; radius: 8
                                label: "" + (index + 1); fontSize: device.u * 2.0; fontWeight: Font.DemiBold
                                tint: win.trackColors[index]; active: index === st.track
                                onPressed: win.call("trackDown", [index])
                                onReleased: win.call("trackUp", [index])
                            }
                            Text { visible: tr.follow === true; anchors.top: parent.top; anchors.right: parent.right
                                text: "F"; color: win.trackColors[index]; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: device.u * 0.8 }
                        }
                    }
                }
            }

            // ---------- pad well ----------
            Region {
                id: well
                l: 0.201; t: 0.273; w: 0.600; h: 0.607
                readonly property string ws: st.workspace || "SPLIT"
                readonly property real gap: h * ivory.height * 0.022
                property var padGrid: st.pads || ({ "rows": [] })
                property var seqGrid: st.seq || ({ "rows": [] })

                Rectangle { id: seqWell
                    visible: well.ws !== "PLAY"
                    x: 0; y: 0; width: parent.width
                    height: well.ws === "SEQ" ? parent.height : (parent.height - well.gap) * 0.537
                    radius: device.u * 1.2; color: Theme.alpha("#000000", 0.16)
                    border.color: Theme.alpha(Theme.border, 0.4)
                    Grid {
                        anchors.fill: parent; anchors.margins: device.u * 0.8
                        columns: 16; spacing: 8
                        Repeater {
                            model: 128
                            Rectangle {
                                readonly property int row: Math.floor(index / 16)
                                readonly property int col: index % 16
                                readonly property var c: ((well.seqGrid.rows || [])[row] || [])[col] || ({})
                                readonly property color tint: ((well.seqGrid.colors || [])[row]) || "#C78080"
                                width: (parent.width - 15 * 8) / 16; height: (parent.height - 7 * 8) / 8
                                radius: device.u * 0.32
                                color: c.play ? (c.on ? tint : Theme.alpha(tint, 0.4)) : (c.on ? tint : Theme.cell)
                                border.color: Theme.alpha(Theme.border, (c.on || c.held || c.latched) ? 0.7 : 0.28)
                                border.width: (c.held || c.latched) ? 2.2 : ((c.play || c.cur) ? 1.8 : 0.7)
                                opacity: c.en === false ? 0.12 : 1
                                Text { visible: c.on === true && c.oct !== undefined && c.oct !== 0
                                    anchors.top: parent.top; anchors.right: parent.right; anchors.rightMargin: 2
                                    text: c.oct > 0 ? "+" + c.oct : "" + c.oct; color: Theme.ink; font.family: Theme.mono; font.weight: Font.Black; font.pixelSize: Math.max(5, device.u * 0.7) }
                                MouseArea {
                                    anchors.fill: parent
                                    onPressed: {
                                        if (c.en === false) return
                                        var page = well.seqGrid.page || 0
                                        if (well.seqGrid.kind === "texture") win.call("texAuto", [row, page * 16 + col])
                                        else win.call("stepDown", [row, page * 16 + col])
                                    }
                                    onReleased: {
                                        if (c.en === false) return
                                        var page = well.seqGrid.page || 0
                                        if (well.seqGrid.kind !== "texture") win.call("stepUp", [row, page * 16 + col])
                                    }
                                }
                            }
                        }
                    }
                    // page-jump takeover (mode button held)
                    PageJump { anchors.fill: parent; anchors.margins: device.u * 0.8; info: st.pageJump || ({}); u: device.u; onJump: (i) => win.call("jumpPage", [i]) }
                }

                Column {
                    visible: well.ws === "PLAY"
                    x: 0; y: 0; width: parent.width; height: parent.height; spacing: device.u * 0.6
                    Row {
                        width: parent.width; height: device.u * 1.6; spacing: device.u * 0.25
                        Repeater { model: st.steps || 16
                            Rectangle { width: (parent.width - device.u * 0.25 * ((st.steps || 16) - 1)) / (st.steps || 16); height: device.u * 0.6
                                anchors.verticalCenter: parent.verticalCenter; radius: device.u * 0.15
                                color: index === st.playhead ? (st.trackColor || "#C78080") : Theme.alpha(st.trackColor || "#C78080", 0.15) } }
                    }
                }

                Rectangle { id: perfWell
                    visible: well.ws !== "SEQ"
                    x: 0; width: parent.width
                    y: well.ws === "PLAY" ? device.u * 2.2 : seqWell.height + well.gap
                    height: parent.height - y
                    radius: device.u * 1.2; color: Theme.alpha("#000000", 0.16)
                    border.color: Theme.alpha(Theme.border, 0.4)
                    Grid {
                        anchors.fill: parent; anchors.margins: device.u * 0.8
                        columns: 8; spacing: 8
                        Repeater {
                            model: 32
                            Pad {
                                readonly property int row: Math.floor(index / 8)
                                readonly property int col: index % 8
                                readonly property var p: ((well.padGrid.rows || [])[row] || [])[col] || ({})
                                width: (parent.width - 7 * 8) / 8; height: (parent.height - 3 * 8) / 4
                                u: device.u
                                label: p.label || ""; sub: p.sub || ""; tint: p.color || "#C78080"
                                level: p.level || 0; emph: p.emph === true; dim: p.dim === true
                                root: p.sub === "root"
                                onPressed: { if (p.act && p.act.length) win.call("padDown", [p.act]) }
                                onReleased: { if (p.act && p.act.length) win.call("padUp", [p.act]) }
                            }
                        }
                    }
                    PageJump { anchors.fill: parent; anchors.margins: device.u * 0.8; info: st.pageJump || ({}); u: device.u; onJump: (i) => win.call("jumpPage", [i]) }
                }
            }

            // ---------- mode bar ----------
            Region { l: 0.201; t: 0.899; w: 0.600; h: 0.054
                Row {
                    anchors.fill: parent; spacing: device.u * 0.8
                    Cap {
                        width: (parent.width - device.u * 0.8 * 7) / 8; height: parent.height
                        u: device.u; radius: 8; label: "SHIFT"; tint: "#9BA35F"; active: st.shift === true
                        onPressed: win.call("shift", [true]); onReleased: win.call("shift", [false])
                    }
                    Repeater {
                        model: (st.modes || []).length
                        Cap {
                            readonly property var modelData: st.modes[index]
                            width: (parent.width - device.u * 0.8 * 7) / 8; height: parent.height
                            u: device.u; radius: 8; label: modelData.name; tint: modelData.color; active: modelData.active
                            onPressed: win.call("modeDown", [modelData.name]); onReleased: win.call("modeUp", [modelData.name])
                        }
                    }
                }
            }

            // ---------- logo ----------
            Region { l: 0.824; t: 0.030; w: 0.158; h: 0.152
                Column { anchors.centerIn: parent; spacing: device.u * 0.4
                    Item { width: device.u * 9.4; height: device.u * 8.8; anchors.horizontalCenter: parent.horizontalCenter
                        Repeater { model: [[0.5,0.05,"#9BA35F"],[0.80,0.22,"#C78080"],[0.86,0.57,"#28656A"],[0.74,0.83,"#9BA35F"],[0.50,0.96,"#9BA35F"],[0.19,0.85,"#28656A"],[0.06,0.54,"#C78080"],[0.19,0.24,"#28656A"]]
                            Rectangle { width: device.u * 1.0; height: width; radius: width / 2; color: modelData[2]
                                x: parent.width * modelData[0] - width / 2; y: parent.height * modelData[1] - height / 2 } } }
                    Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Polyharmonicon"; color: Theme.ink
                        font.family: "Liberation Sans Narrow, Arial Narrow, sans-serif"; font.weight: Font.DemiBold;
                        font.pixelSize: device.u * 3.0; fontSizeMode: Text.HorizontalFit; width: device.u * 15; horizontalAlignment: Text.AlignHCenter }
                    Row { anchors.horizontalCenter: parent.horizontalCenter; height: device.u * 0.62
                        Rectangle { width: device.u * 4; height: parent.height; color: Theme.petrol }
                        Rectangle { width: device.u * 4; height: parent.height; color: Theme.chartreuse }
                        Rectangle { width: device.u * 4; height: parent.height; color: Theme.pink } }
                }
            }

            // ---------- encoder grid ----------
            Region { l: 0.818; t: 0.263; w: 0.166; h: 0.474
                Grid {
                    anchors.fill: parent; columns: 2
                    Repeater {
                        model: (st.knobs || []).length
                        Item {
                            readonly property var modelData: st.knobs[index]
                            width: parent.width / 2; height: parent.height / 4
                            Dial {
                                anchors.horizontalCenter: parent.horizontalCenter; anchors.top: parent.top
                                width: Math.min(parent.width, parent.height * 0.62) * 1.05; height: width
                                value: modelData.value; tint: modelData.color; u: device.u
                                modulated: modelData.modulated === true
                                onMoved: (v) => win.call("encoder", [index, v])
                                onReset: win.call("encoderReset", [index])
                                onLongPressed: win.call("encoderLong", [index])
                            }
                            Column { anchors.bottom: parent.bottom; anchors.horizontalCenter: parent.horizontalCenter
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.readout === "" ? "—" : modelData.readout
                                    color: Theme.ink; font.family: Theme.mono; font.weight: Font.DemiBold; font.pixelSize: Math.max(6, device.u * 1.15)
                                    elide: Text.ElideRight; width: parent.parent.width }
                                Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.legend
                                    color: Theme.label; font.family: Theme.mono; font.weight: Font.DemiBold; font.pixelSize: Math.max(6, device.u * 1.05) }
                            }
                        }
                    }
                }
            }

            // ---------- workspace + octave ----------
            Region { l: 0.824; t: 0.760; w: 0.155; h: 0.117
                Column {
                    anchors.fill: parent; spacing: device.u * 1.4
                    Row { spacing: device.u * 0.8
                        Repeater { model: ["SEQ", "SPLIT", "PLAY"]
                            Cap { width: device.u * 6; height: device.u * 4.6; u: device.u; radius: 8
                                label: modelData; fontSize: device.u * 0.95; tint: st.trackColor || "#C78080"
                                active: st.workspace === modelData
                                onPressed: win.call("workspace", [modelData]) } }
                    }
                    Row { spacing: device.u * 0.8
                        Repeater { model: [-1, 1]
                            Cap { width: device.u * 9; height: device.u * 4.4; u: device.u; radius: 8
                                label: st.shift ? (modelData > 0 ? "▲" : "▼") : (modelData > 0 ? "+" : "−")
                                legend: st.octCaption || "OCT"; active: st.shift === true; tint: st.trackColor || "#C78080"
                                fontSize: device.u * 1.5
                                onPressed: win.call("octave", [modelData]) } }
                    }
                }
            }
        }
    }
}
