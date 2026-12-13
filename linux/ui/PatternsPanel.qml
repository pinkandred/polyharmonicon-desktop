import QtQuick

// PATTERNS: sixteen cards (4×4), each showing a miniature of the pattern's real content
// (rows = the eight tracks of the current track page, columns = the first 16 steps), and the pattern operations beneath.
Plate {
    id: pp
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    radius: 8 * Theme.u
    readonly property real pad: 12 * Theme.u

    Text { x: pp.pad + 2 * Theme.u; y: 9 * Theme.u; text: "02   PATTERNS"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }

    Grid {
        id: cards
        x: pp.pad; y: 36 * Theme.u
        columns: 4; spacing: 6 * Theme.u
        readonly property real cw: (pp.width - 2 * pp.pad - 3 * spacing) / 4
        readonly property real ch: (pp.height - 149*Theme.u)/4
        Repeater {
            model: 16
            delegate: Item {
                id: card
                objectName: "pat" + index
                width: cards.cw; height: cards.ch
                readonly property var info: dk.patterns[index]
                readonly property bool active: info.active
                readonly property bool has: info.has
                readonly property color base: active ? Theme.amber
                    : has ? Theme.mix(Theme.pattern[index], Theme.creamHi, 0.29) : Theme.lighter(Theme.shell,0.48)
                readonly property string sig: info.mini.join("") + "|" + dk.trackPage
                onSigChanged: mini.requestPaint()
                Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.alpha("#000000", 0.35); anchors.topMargin: Theme.u * (card.active ? 0.5 : 1.6) }
                // studio skin: a machined pocket round each pattern cap
                Rectangle { visible: Theme.studio; anchors.fill: parent; anchors.margins: -1.2 * Theme.u; radius: 6 * Theme.u; color: "#4E455F"; border.color: Theme.shellShadow; border.width: Math.max(1, Theme.u) }
                Rectangle {
                    id: face
                    anchors.fill: parent; anchors.topMargin: card.active ? Theme.u * 1.2 : 0; anchors.bottomMargin: card.active ? -Theme.u * 1.2 : 0
                    radius: 4 * Theme.u
                    gradient: Gradient { orientation: Gradient.Vertical
                        GradientStop { position: 0; color: Theme.lighter(card.base, card.has || card.active ? 0.10 : 0.0) }
                        GradientStop { position: 1; color: Theme.darker(card.base, 0.10) } }
                    opacity: card.has || card.active ? 1 : 0.92
                    border.color: card.active ? Theme.ink : Theme.darker(card.base, 0.35); border.width: card.active ? Math.max(2, Theme.u * 2) : 1
                    // studio skin: resin cap, glossy crown, darker lower edge
                    Rectangle { visible: Theme.studio; anchors.fill: parent; anchors.margins: Theme.u; radius: 3 * Theme.u; gradient: Gradient { orientation: Gradient.Vertical
                        GradientStop { position: 0; color: "#40FFFFFF" } GradientStop { position: 0.3; color: "#0CFFFFFF" } GradientStop { position: 0.65; color: "#00FFFFFF" } GradientStop { position: 1; color: "#2A301E08" } } }
                    Rectangle { visible: Theme.studio; x: 3 * Theme.u; y: 1.1 * Theme.u; width: parent.width - 6 * Theme.u; height: 1.1 * Theme.u; radius: height / 2; color: "#80FFFFFF" }
                    Text { x: 6 * Theme.u; y: 4 * Theme.u; text: ("0" + (index + 1)).slice(-2); color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 12 * Theme.u }
                    Rectangle {
                        visible: card.active
                        anchors.right: parent.right; anchors.rightMargin: 7 * Theme.u
                        y: 8 * Theme.u; width: 7 * Theme.u; height: width; radius: width / 2
                        color: Theme.ink
                    }
                    Canvas {
                        id: mini
                        visible: card.has
                        x: 5 * Theme.u; y: 22 * Theme.u; width: parent.width - 10 * Theme.u; height: parent.height - 27 * Theme.u
                        onPaint: {
                            var g = getContext("2d"); g.reset()
                            var rows = card.info.mini.slice(dk.trackPage * 8, dk.trackPage * 8 + 8), cw = width / 16, chh = height / 8
                            g.fillStyle = Qt.rgba(0.05, 0.12, 0.10, 0.20)
                            for (var r = 0; r < 8; r++) for (var c = 0; c < 16; c++)
                                g.fillRect(c * cw + cw * 0.18, r * chh + chh * 0.22, cw * 0.64, chh * 0.56)
                            g.fillStyle = Qt.rgba(0.08, 0.13, 0.11, 0.92)
                            for (var r2 = 0; r2 < 8; r2++) { var s = rows[r2]; for (var c2 = 0; c2 < 16; c2++) if (s.charAt(c2) === "1")
                                g.fillRect(c2 * cw + cw * 0.06, r2 * chh + chh * 0.1, cw * 0.88, chh * 0.8) }
                        }
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: pp.call("deskPattern", [index]) }
            }
        }
    }
    Grid {
        id: ops
        x: pp.pad; y: cards.y + 4 * cards.ch + 3 * 6 * Theme.u + 12 * Theme.u
        columns: 2; spacing: 8 * Theme.u
        readonly property real bw: (pp.width - 2 * pp.pad - spacing) / 2
        Repeater {
            model: [["COPY", "copy"], ["DUPLICATE", "duplicate"], ["PASTE", "paste"], ["MUTATE", "mutate"]]
            KeyButton { physical: !Theme.studio && modelData[1] !== "mutate"; dark: Theme.studio && modelData[1] === "mutate"; objectName: "op-" + modelData[1]; width: ops.bw; height: (Theme.studio ? 30 : 27) * Theme.u; text: modelData[0]; fontSize: 10.5 * Theme.u
                active: modelData[1] === "paste" && false
                onClicked: pp.call("deskPatternOp", [modelData[1]]) }
        }
    }
}
