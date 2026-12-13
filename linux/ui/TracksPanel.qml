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

    Text { x: tp.pad + 2 * Theme.u; y: 9 * Theme.u; text: "02   TRACKS"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }
    KeyButton { objectName: "trackPage"; anchors.right: parent.right; anchors.rightMargin: tp.pad; y: 5 * Theme.u; width: 78 * Theme.u; height: 24 * Theme.u; fontSize: 11 * Theme.u
        dark: dk.trackPage === 0; active: dk.trackPage === 1; tint: Theme.brass; text: "PAGE " + (dk.trackPage + 1) + (dk.trackPage === 0 ? " ▾" : " ▴")
        onClicked: tp.call("deskTrackPage", []) }

    Row {
        x:tp.pad; y:38*Theme.u; spacing:5*Theme.u
        Repeater {
            model:8
            KeyButton {
                readonly property int trk: dk.trackPage*8+index
                readonly property var info:dk.tracks[trk]
                objectName:"trk"+trk
                width:(tp.width-2*tp.pad-35*Theme.u)/8; height:46*Theme.u
                active:tp.st.track===trk; dark:true
                opacity:info.muted ? 0.5 : 1
                onClicked:tp.call("deskTrack",[trk])
                Column { anchors.centerIn:parent
                    Text { text:(trk+1)+" "+info.name; color:active ? Theme.ink : Theme.screenInk; font.family:Theme.sans; font.bold:true; font.pixelSize:11*Theme.u }
                    Text { text:info.engine; color:active ? Theme.ink : Theme.track[trk]; font.family:Theme.mono; font.pixelSize:10*Theme.u }
                }
            }
        }
    }
    // octave
    Item {
        x: (parent.width-width)/2; width: 235*Theme.u; height: 34 * Theme.u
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
