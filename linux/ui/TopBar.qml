import QtQuick
import QtQuick.Controls
import QtQuick.Layouts


Plate {
    id: bar
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    screws: true
    radius: 9 * Theme.u

    RowLayout {
        id: rowL
        anchors.fill: parent; anchors.leftMargin: 5 * Theme.u; anchors.rightMargin: 5 * Theme.u; spacing: 12 * Theme.u

        // ---- logo + wordmark ----
        Item {
            Layout.fillWidth: true; Layout.minimumWidth: 200 * Theme.u; Layout.fillHeight: true
            Logo { visible: !Theme.night; x: 4*Theme.u; size: 68*Theme.u; anchors.verticalCenter: parent.verticalCenter }
            Item {
                visible: Theme.night; width: 74*Theme.u; height: width; anchors.verticalCenter: parent.verticalCenter
                Repeater {
                    model: 3
                    Rectangle { anchors.centerIn: parent; width: parent.width*0.94; height: width*0.42
                        radius: height/2; rotation: 60*index; color: "transparent"; border.color: "#F3BD96"; border.width: Math.max(1,1.6*Theme.u) }
                }
                Rectangle { anchors.centerIn: parent; width: 15*Theme.u; height: width; radius: width/2; color: Theme.lcd }
            }
            Column {
                x: 88*Theme.u; width: parent.width-x; anchors.verticalCenter: parent.verticalCenter; spacing: 2*Theme.u
                Text { width: parent.width; text: Theme.night ? "Polyharmonicon" : "polyharmonicon"; font.family: Theme.night ? "serif" : Theme.sans; font.italic: Theme.night; font.bold: !Theme.night
                    color: Theme.panelPrint; font.letterSpacing: (Theme.night ? -1 : -2)*Theme.u; font.pixelSize: 48*Theme.u; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 8 }
                Text { text: Theme.night ? "N O C T U R N E     /     A S T R A" : "SYNTHESIS   +   SEQUENCE   +   TAPE"; color: Theme.panelDetail; font.family: Theme.mono
                    width: parent.width; font.pixelSize: 11*Theme.u; font.letterSpacing: 1.9*Theme.u; fontSizeMode: Text.HorizontalFit; minimumPixelSize: 6 }
            }
        }

        // ---- transport ----
        Rectangle {
            id: tstrip
            Layout.preferredWidth: 252 * Theme.u; Layout.preferredHeight: 82 * Theme.u; radius: 6 * Theme.u; color: "transparent"
            border.width: 0

            Row {
                anchors.centerIn: parent; spacing: 17 * Theme.u
                KeyButton { dark: false; id: playKey; objectName: "playKey"; width: 64 * Theme.u; height: 64 * Theme.u; glowColor: Theme.amber; active: st.playing; symbol: "play"; fontSize: 27 * Theme.u
                    onClicked: bar.call("togglePlay", []) }
                KeyButton { dark: false; objectName: "stopKey"; width: 64 * Theme.u; height: 64 * Theme.u; symbol: "stop"; fontSize: 25 * Theme.u; onClicked: bar.call("stop", []) }
                KeyButton { dark: false; objectName: "recKey"; width: 64 * Theme.u; height: 64 * Theme.u; glowColor: "#FF5A2A"; active: st.recording; symbol: "record"; inkColor: "#C42B50"; fontSize: 27 * Theme.u
                    onClicked: bar.call("toggleRecord", []) }
            }
        }

        // ---- tempo ----
        Rectangle {
            id: bpm
            objectName: "bpm"
            Layout.preferredWidth: 104 * Theme.u; Layout.preferredHeight: 68 * Theme.u; radius: 6 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u * 1.5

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
        objectName: "orbitSettings"
        parent: Overlay.overlay
        readonly property real u: Math.max(0.8, Theme.u)
        readonly property int slot: bar.dk.projectSlot
        readonly property bool occupied: !!bar.dk.slotHasData[slot]
        readonly property var actions: bar.dk.menu.filter(m =>
            !["PROJECT SLOT", "SAVE PROJECT", "LOAD PROJECT", "MIDI SYNC"].includes(m.name))
        function choose(i) {
            if (i >= 0 && i < 8 && i !== slot) bar.call("deskSlot", [i])
        }
        width: 708*u
        height: Math.min(Overlay.overlay.height-32*u, (378 + (actions.length ? 30 + 44*Math.ceil(actions.length/2) : 0))*u)
        anchors.centerIn: Overlay.overlay
        margins: -1
        focus: true
        padding: 22*u
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle {
            radius: 16*settings.u
            color: Theme.finish.shell
            border.color: Theme.petrolDeep
            border.width: 2
            Rectangle {
                anchors.fill: parent; anchors.margins: 3; radius: parent.radius-2
                gradient: Gradient {
                    GradientStop { position: 0; color: "#37FFFFFF" }
                    GradientStop { position: 0.06; color: "#05FFFFFF" }
                    GradientStop { position: 1; color: "#17000000" }
                }
                border.color: "#65FFFFFF"
            }
        }
        component Legend: Text {
            color: Theme.panelPrint
            font.family: Theme.sans
            font.bold: true
            font.pixelSize: 13*settings.u
            font.letterSpacing: 1.2*settings.u
        }
        contentItem: Column {
            spacing: 12*settings.u
            Item {
                width: parent.width; height: 36*settings.u
                Logo { size: 30*settings.u; ink: Theme.panelPrint; anchors.verticalCenter: parent.verticalCenter }
                Legend { x: 44*settings.u; text: "PROJECT & SETTINGS"; font.pixelSize: 18*settings.u; anchors.verticalCenter: parent.verticalCenter }
                KeyButton { objectName: "closeSettings"; anchors.right: parent.right; width: 85*settings.u; height: parent.height
                    text: "DONE"; dark: true; fontSize: 12*settings.u; onClicked: settings.close() }
            }
            Rectangle {
                width: parent.width; height: 136*settings.u; radius: 10*settings.u
                color: Theme.petrolDeep
                Item {
                    id: dial
                    width: 128*settings.u; height: width; anchors.verticalCenter: parent.verticalCenter
                    Repeater {
                        model: 8
                        Legend {
                            readonly property real a: (index/7-0.5)*Math.PI*1.5
                            x: dial.width*(0.5+0.425*Math.sin(a))-width/2
                            y: dial.height*(0.5-0.425*Math.cos(a))-height/2
                            text: index+1; color: index===settings.slot ? Theme.lcd : Theme.screenDim
                            MouseArea { anchors.fill: parent; anchors.margins: 6*settings.u; onClicked: settings.choose(index) }
                        }
                    }
                    Rectangle {
                        anchors.centerIn: parent; width: 82*settings.u; height: width; radius: width/2
                        color: Theme.ink; border.color: Theme.screenFaint
                        Rectangle { anchors.fill: parent; anchors.margins: 5*settings.u; radius: width/2
                            gradient: Gradient {
                                GradientStop { position: 0; color: Theme.lighter(Theme.darkKey,0.32) }
                                GradientStop { position: 1; color: Theme.darkKey }
                            }
                        }
                        Item {
                            anchors.fill: parent; rotation: -135+270*settings.slot/7
                            Behavior on rotation { NumberAnimation { duration: 80 } }
                            Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 3*settings.u
                                width: 4*settings.u; height: 19*settings.u; radius: 2; color: Theme.lcd }
                        }
                        MouseArea {
                            objectName: "projectDial"; anchors.fill: parent
                            property real origin
                            property int initial
                            onPressed: m => { origin=m.y; initial=settings.slot }
                            onPositionChanged: m => {
                                if (pressed) settings.choose(Math.max(0,Math.min(7,initial+Math.round((origin-m.y)/(14*settings.u)))))
                            }
                            onWheel: w => settings.choose(settings.slot+(w.angleDelta.y>0 ? 1 : -1))
                        }
                    }
                }
                Column {
                    x: 140*settings.u; y: 16*settings.u; spacing: 9*settings.u
                    Legend { text: "SLOT  0"+(settings.slot+1)+"    /    "+(settings.occupied ? "OCCUPIED" : "EMPTY")
                        font.family: Theme.mono; color: Theme.lcd }
                    Row {
                        spacing: 6*settings.u
                        Repeater {
                            model: 8
                            KeyButton {
                                objectName: "slot-"+index; width: 32*settings.u; height: 33*settings.u
                                text: index+1; fontSize: 13*settings.u; active: settings.slot===index; dark: true
                                onClicked: settings.choose(index)
                                Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 25*settings.u
                                    width: 10*settings.u; height: 2*settings.u; visible: !!bar.dk.slotHasData[index]
                                    color: index===settings.slot ? Theme.ink : Theme.lcd }
                            }
                        }
                    }
                    Row {
                        spacing: 8*settings.u
                        KeyButton { objectName: "saveSlot"; width: 145*settings.u; height: 36*settings.u; text: "SAVE"; fontSize: 12*settings.u; onClicked: bar.call("deskSave",[]) }
                        KeyButton { objectName: "loadSlot"; width: 145*settings.u; height: 36*settings.u; text: "LOAD"; fontSize: 12*settings.u; enabled: settings.occupied; onClicked: bar.call("deskLoad",[]) }
                    }
                }
                Rectangle { x: 458*settings.u; y: 14*settings.u; width: 1; height: parent.height-2*y; color: Theme.darkKey }
                Column {
                    x: 476*settings.u; width: 170*settings.u; anchors.verticalCenter: parent.verticalCenter; spacing: 10*settings.u
                    Legend { anchors.horizontalCenter: parent.horizontalCenter; text: "CLOCK"; color: Theme.screenDim }
                    Rectangle {
                        objectName: "clockSwitch"; anchors.horizontalCenter: parent.horizontalCenter
                        width: 88*settings.u; height: 38*settings.u; radius: height/2; color: Theme.darkKey
                        Rectangle { x: bar.dk.midiSync ? parent.width-width-4*settings.u : 4*settings.u
                            y: 4*settings.u; width: 30*settings.u; height: width; radius: width/2
                            color: bar.dk.midiSync ? Theme.amber : Theme.keyFace
                            Behavior on x { NumberAnimation { duration: 95 } }
                        }
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: bar.call("deskMenu",["MIDI SYNC"]) }
                    }
                    Legend { anchors.horizontalCenter: parent.horizontalCenter; text: bar.dk.midiSync ? "MIDI SYNC" : "INTERNAL"; color: Theme.lcd }
                }
            }
            Legend { text: "FINISH"; height: 19*settings.u }
            Row {
                spacing: 8*settings.u
                Repeater {
                    model: Theme.finishes
                    delegate: Rectangle {
                        required property var modelData
                        objectName: "finish-"+modelData.name
                        readonly property bool selected: modelData.name===Theme.finish.name
                        width: 104*settings.u; height: 94*settings.u; radius: 8*settings.u
                        color: Theme.petrolDeep; border.width: 2; border.color: selected ? Theme.lcd : pick.containsMouse ? Theme.screenInk : Theme.petrolDeep
                        Rectangle {
                            x: 6*settings.u; y: x; width: parent.width-2*x; height: 56*settings.u; radius: 5*settings.u; color: modelData.shell
                            Rectangle { x: 8*settings.u; y: x; width: parent.width-2*x; height: 19*settings.u; radius: 3*settings.u; color: modelData.glass
                                Rectangle { anchors.centerIn: parent; width: parent.width*0.6; height: 3*settings.u; color: modelData.light }
                            }
                            Row { x: 8*settings.u; y: 32*settings.u; spacing: 3*settings.u
                                Repeater { model: [modelData.lamp,modelData.key,modelData.root,modelData.key]
                                    Rectangle { width: 16.5*settings.u; height: 15*settings.u; radius: 3*settings.u; color: modelData; border.color: "#44000000" }
                                }
                            }
                        }
                        Legend { anchors.horizontalCenter: parent.horizontalCenter; y: 69*settings.u; text: modelData.name.toUpperCase()
                            color: selected ? Theme.lcd : Theme.screenInk; font.pixelSize: 11*settings.u }
                        MouseArea { id: pick; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: Theme.preferences.finish=modelData.name }
                    }
                }
            }
            Legend { text: "INSTRUMENT"; visible: settings.actions.length>0; height: 18*settings.u }
            Flickable {
                width: parent.width; height: Math.max(0,settings.availableHeight-y)
                clip: true; contentHeight: actionsGrid.height; boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar { }
                Grid {
                    id: actionsGrid; columns: 2; spacing: 6*settings.u
                    Repeater {
                        model: settings.actions
                        KeyButton {
                            width: 324*settings.u; height: 38*settings.u; dark: true
                            objectName: "menu-"+modelData.name
                            Text { anchors.centerIn: parent; width: parent.width-20*settings.u; color: Theme.screenInk
                                text: modelData.label; font.family: Theme.sans; font.bold: true; font.pixelSize: 13*settings.u
                                minimumPixelSize: 8; fontSizeMode: Text.HorizontalFit; elide: Text.ElideRight }
                            onClicked: bar.call("deskMenu",[modelData.name])
                        }
                    }
                }
            }
        }
    }
}
