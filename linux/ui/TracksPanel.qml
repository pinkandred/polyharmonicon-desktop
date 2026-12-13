import QtQuick

// TRACKS: eight rows, always visible. The selected track has a dark inset and retains its colour chip. The instrument has sixteen tracks:
// the eight rows are one PAGE of them (PAGE 1 = tracks 1–8, PAGE 2 = tracks 9–16) and behave identically on either page.
Plate {
    id: tp
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    radius: 8 * Theme.u
    readonly property real pad: 12 * Theme.u

    Text { x: tp.pad + 2 * Theme.u; y: 9 * Theme.u; text: "01   TRACKS"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }
    KeyButton { objectName: "trackPage"; anchors.right: parent.right; anchors.rightMargin: tp.pad; y: 5 * Theme.u; width: 78 * Theme.u; height: 24 * Theme.u; fontSize: 11 * Theme.u
        dark: dk.trackPage === 0; active: dk.trackPage === 1; tint: Theme.brass; text: "PAGE " + (dk.trackPage + 1) + (dk.trackPage === 0 ? " ▾" : " ▴")
        onClicked: tp.call("deskTrackPage", []) }

    Column {
        x: tp.pad; y: 36 * Theme.u; spacing: 4 * Theme.u
        Repeater {
            model: 8
            delegate: Item {
                id: row
                objectName: "trk" + index
                readonly property int trk: dk.trackPage * 8 + index              // the track this selector addresses on the current page
                readonly property var ti: dk.tracks[trk]
                readonly property bool sel: st.track === trk
                readonly property color tc: Theme.track[trk]
                width: tp.width - 2 * tp.pad; height: (tp.height - 117*Theme.u)/8
                Rectangle {
                    anchors.fill: parent; radius: 4 * Theme.u
                    gradient: Gradient { orientation: Gradient.Vertical
                        GradientStop { position: 0; color: row.sel ? Theme.petrolHi : (rowMa.containsMouse ? Theme.creamHi : Theme.lighter(Theme.shell,0.52)) }
                        GradientStop { position: 1; color: row.sel ? Theme.petrolDeep : Theme.lighter(Theme.shell,0.12) } }
                    border.color: row.sel ? Theme.ink : Theme.shellShadow; border.width: row.sel ? Math.max(1.5, Theme.u * 1.5) : 1
                }
                Text { x: 9 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: row.trk + 1; color: row.sel ? Theme.amber : Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
                Rectangle { x: 30 * Theme.u; anchors.verticalCenter: parent.verticalCenter; width: 10 * Theme.u; height: 10 * Theme.u; radius: 5 * Theme.u
                    color: row.tc; border.color: Theme.darker(row.tc, 0.4); border.width: 1; opacity: row.ti.muted ? 0.35 : 1 }
                Text { x: 52 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: row.ti.name
                    color: row.sel ? Theme.creamHi : Theme.ink; opacity: row.ti.muted ? 0.45 : 1; font.family: Theme.sans; font.bold: row.sel; font.pixelSize: 12.5 * Theme.u; font.letterSpacing: 0.8 * Theme.u }
                Text { anchors.right: parent.right; anchors.rightMargin: 9 * Theme.u; anchors.verticalCenter: parent.verticalCenter; text: row.ti.engine
                    color: row.sel ? Theme.lcd : Theme.inkSoft; font.family: Theme.narrow; font.pixelSize: 10.5 * Theme.u; font.letterSpacing: 0.6 * Theme.u }
                MouseArea { id: rowMa; anchors.fill: parent; hoverEnabled: true; onClicked: tp.call("deskTrack", [row.trk]) }
            }
        }
    }
    // octave
    Item {
        anchors.bottom: parent.bottom; anchors.bottomMargin: 12 * Theme.u; x: tp.pad; width: parent.width - 2 * tp.pad; height: 34 * Theme.u
        readonly property bool pitched: st.trackType === "melodic" || st.trackType === "chord"
        Text { anchors.verticalCenter: parent.verticalCenter; text: "OCTAVE"; color: Theme.panelPrint; opacity: parent.pitched ? 1 : 0.4
            font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u; font.letterSpacing: 1 * Theme.u }
        Row { anchors.right: parent.right; spacing: 6 * Theme.u; opacity: parent.pitched ? 1 : 0.4
            KeyButton { physical: !Theme.studio; objectName: "octDown"; width: 40 * Theme.u; height: 32 * Theme.u; text: "−"; fontSize: 17 * Theme.u; onClicked: tp.call("deskOctave", [-1]) }
            Rectangle { width: 46 * Theme.u; height: 32 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u
                Text { anchors.centerIn: parent; text: 3 + dk.octave; color: Theme.screenInk; font.family: Theme.mono; font.bold: true; font.pixelSize: 16 * Theme.u } }
            KeyButton { physical: !Theme.studio; objectName: "octUp"; width: 40 * Theme.u; height: 32 * Theme.u; text: "+"; fontSize: 17 * Theme.u; onClicked: tp.call("deskOctave", [1]) }
        }
    }
}
