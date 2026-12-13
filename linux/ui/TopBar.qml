import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Global transport + project information (cream faceplate, transport keys on a dark strip).
Plate {
    id: bar
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    screws: true
    radius: 9 * Theme.u

    RowLayout {
        id: rowL
        anchors.fill: parent; anchors.leftMargin: 26 * Theme.u; anchors.rightMargin: 26 * Theme.u; spacing: 12 * Theme.u

        // ---- logo + wordmark ----
        Item {
            Layout.fillWidth: true; Layout.minimumWidth: 200 * Theme.u; Layout.fillHeight: true
            Logo { id: logo; x: 4 * Theme.u; anchors.verticalCenter: parent.verticalCenter; size: 64 * Theme.u }
            Column {
                x: 92 * Theme.u; width: parent.width - 92 * Theme.u; anchors.verticalCenter: parent.verticalCenter; spacing: 6 * Theme.u
                Text { width: parent.width; text: "POLYHARMONICON"; color: Theme.ink; font.family: Theme.sans; font.bold: true
                    font.pixelSize: 31 * Theme.u; minimumPixelSize: 6; fontSizeMode: Text.HorizontalFit; font.letterSpacing: 3 * Theme.u; elide: Text.ElideNone }
                Text { width: parent.width; text: "SEQUENCER  /  SYNTHESIZER  /  TAPE"; color: Theme.inkSoft; font.family: Theme.narrow
                    font.pixelSize: 13 * Theme.u; minimumPixelSize: 8; fontSizeMode: Text.HorizontalFit; font.letterSpacing: 2 * Theme.u }
            }
        }

        // ---- transport ----
        Rectangle {
            id: tstrip
            Layout.preferredWidth: 292 * Theme.u; Layout.preferredHeight: 68 * Theme.u; radius: 6 * Theme.u; color: Theme.petrolDeep
            border.color: "#031012"; border.width: Theme.u * 1.5
            BorderImage { visible: Theme.studio; x: 0; y: 0; width: tstrip.width * k; height: tstrip.height * k; scale: 1 / k; readonly property real k: 3 / Math.min(1, Theme.u); transformOrigin: Item.TopLeft
                source: "assets/skin/screen-frame.png"; border { left: 40; right: 40; top: 40; bottom: 40 }
                horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
            Row {
                anchors.centerIn: parent; spacing: 4 * Theme.u
                KeyButton { physical: true; id: playKey; objectName: "playKey"; width: 82 * Theme.u; height: 40 * Theme.u; art: Theme.studio ? "assets/skin/transport-play.png" : ""; artLit: Theme.studio ? "assets/skin/transport-play-lit.png" : ""; glowColor: "#35E8DA"; active: st.playing; capColor: "#0A4A3A"; inkColor: "#BFEFE0"; text: "▶"; fontSize: 27 * Theme.u
                    onClicked: bar.call("togglePlay", []) }
                KeyButton { physical: true; objectName: "stopKey"; width: 82 * Theme.u; height: 40 * Theme.u; art: Theme.studio ? "assets/skin/transport-stop.png" : ""; capColor: "#E8D8B3"; text: "■"; fontSize: 25 * Theme.u; onClicked: bar.call("stop", []) }
                KeyButton { physical: true; objectName: "recKey"; width: 82 * Theme.u; height: 40 * Theme.u; art: Theme.studio ? "assets/skin/transport-rec.png" : ""; artLit: Theme.studio ? "assets/skin/transport-rec-lit.png" : ""; glowColor: "#FF5A2A"; active: st.recording; capColor: "#A81D14"; inkColor: "#FFF0CD"; text: "●"; fontSize: 27 * Theme.u
                    onClicked: bar.call("toggleRecord", []) }
            }
        }

        // ---- tempo ----
        Rectangle {
            id: bpm
            objectName: "bpm"
            Layout.preferredWidth: 104 * Theme.u; Layout.preferredHeight: 68 * Theme.u; radius: 6 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u * 1.5
            BorderImage { visible: Theme.studio && true; x: 0; y: 0; width: bpm.width * k; height: bpm.height * k; scale: 1 / k; readonly property real k: 3 / Math.min(1, Theme.u); transformOrigin: Item.TopLeft
        source: "assets/skin/screen-frame.png"; border { left: 40; right: 40; top: 40; bottom: 40 }
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
            Column { anchors.centerIn: parent; spacing: 0
                GlowText { anchors.horizontalCenter: parent.horizontalCenter; text: (st.bpm || 128).toFixed(1); color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 27 * Theme.u }
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: "BPM"; color: Theme.lcdFaint; font.family: Theme.narrow; font.pixelSize: 11 * Theme.u; font.letterSpacing: 1.5 * Theme.u }
            }
            MouseArea {
                anchors.fill: parent; property real y0: 0; property int b0: 128
                onPressed: (m) => { y0 = m.y; b0 = st.bpm || 128 }
                onPositionChanged: (m) => { if (pressed) bar.call("setBPM", [Math.max(40, Math.min(250, Math.round(b0 + (y0 - m.y) / (1.6 * Theme.u))))]) }
                onWheel: (w) => bar.call("setBPM", [Math.max(40, Math.min(250, (st.bpm || 128) + (w.angleDelta.y > 0 ? 1 : -1)))])
                onDoubleClicked: bar.call("setBPM", [128])
            }
        }

        // ---- scale / clock / project ----
        Choice { Layout.preferredWidth: 56 * Theme.u; Layout.preferredHeight: 50 * Theme.u; caption: "KEY"; model: dk.keyNames; current: dk.root; fontSize: 13 * Theme.u
            onPicked: (i) => bar.call("deskScale", [i, dk.scale]) }
        Choice { Layout.preferredWidth: 104 * Theme.u; Layout.preferredHeight: 50 * Theme.u; caption: "SCALE"; model: dk.scales; fontSize: 13 * Theme.u
            current: Math.max(0, dk.scales.indexOf(dk.scale)); onPicked: (i) => bar.call("deskScale", [dk.root, dk.scales[i]]) }
        Choice { visible: Theme.designW > 1640; Layout.preferredWidth: 104 * Theme.u; Layout.preferredHeight: 50 * Theme.u; caption: "CLOCK"; model: ["INTERNAL", "MIDI SYNC"]; current: dk.midiSync ? 1 : 0; fontSize: 12 * Theme.u
            onPicked: (i) => { if ((i === 1) !== dk.midiSync) bar.call("deskMenu", ["MIDI SYNC"]) } }
        Choice { id: proj; objectName: "projectChoice"; visible: Theme.designW > 1640; Layout.preferredWidth: 104 * Theme.u; Layout.preferredHeight: 50 * Theme.u; caption: "PROJECT"; fontSize: 12 * Theme.u
            model: [1,2,3,4,5,6,7,8].map(function (n) { return "Slot " + n + (dk.slotHasData[n - 1] ? "" : " (empty)") })
            current: dk.projectSlot; display: "Slot " + (dk.projectSlot + 1)
            onPicked: (i) => bar.call("deskSlot", [i]) }
        KeyButton {   // settings
            id: gear
            objectName: "gear"
            Layout.preferredWidth: 48 * Theme.u; Layout.preferredHeight: 48 * Theme.u; dark: true
            onClicked: settings.opened ? settings.close() : settings.open()
            Canvas { anchors.centerIn: parent; width: 24 * Theme.u; height: width
                onPaint: { var g = getContext("2d"); g.reset(); g.strokeStyle = "#DCE8D8"; g.fillStyle = "#DCE8D8"; g.lineWidth = width * 0.14
                    var c = width / 2; g.beginPath(); g.arc(c, c, width * 0.26, 0, 6.2832); g.stroke()
                    for (var i = 0; i < 8; i++) { g.save(); g.translate(c, c); g.rotate(i * Math.PI / 4); g.fillRect(-width * 0.07, -width * 0.47, width * 0.14, width * 0.2); g.restore() } } }
        }
    }

    Popup {
        id: settings
        parent: Overlay.overlay
        x: Math.max(4, bar.mapToItem(Overlay.overlay, bar.width, 0).x - width); y: bar.mapToItem(Overlay.overlay, 0, bar.height).y + 6 * Theme.u
        width: 330 * Theme.u; padding: 10 * Theme.u
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle { color: "#08262A"; radius: 6 * Theme.u; border.color: Theme.brass; border.width: Math.max(1, Theme.u) }
        contentItem: Column {
            spacing: 4 * Theme.u
            Text { text: "PROJECT & SETTINGS"; color: Theme.brassHi; font.family: Theme.narrow; font.bold: true; font.pixelSize: 12 * Theme.u; font.letterSpacing: 1.5 * Theme.u }
            Row { spacing: 6 * Theme.u
                KeyButton { width: 150 * Theme.u; height: 30 * Theme.u; dark: true; text: "SAVE → SLOT " + (dk.projectSlot + 1); fontSize: 10 * Theme.u; onClicked: bar.call("deskSave", []) }
                KeyButton { width: 150 * Theme.u; height: 30 * Theme.u; dark: true; text: "LOAD ← SLOT " + (dk.projectSlot + 1); fontSize: 10 * Theme.u; onClicked: bar.call("deskLoad", []) }
            }
            Repeater {
                model: dk.menu.filter(function (m) { return m.name !== "PROJECT SLOT" && m.name !== "SAVE PROJECT" && m.name !== "LOAD PROJECT" })
                delegate: Rectangle {
                    width: 308 * Theme.u; height: 26 * Theme.u; radius: 3 * Theme.u
                    color: rowMa.containsMouse ? "#1B4746" : "transparent"
                    Text { anchors.verticalCenter: parent.verticalCenter; x: 8 * Theme.u; text: modelData.label; color: Theme.screenInk; font.family: Theme.sans; font.pixelSize: 11 * Theme.u }
                    MouseArea { id: rowMa; anchors.fill: parent; hoverEnabled: true; onClicked: bar.call("deskMenu", [modelData.name]) }
                }
            }
        }
    }
}
