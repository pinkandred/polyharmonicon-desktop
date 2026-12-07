import QtQuick
import QtQuick.Controls

// Six live per-track inserts, each housed as an independent physical processor.
Item {
    id: fw
    property var st
    property var dk: st.desk
    property string uiMode: "FX"
    signal call(string name, var args)
    signal select(var s)
    readonly property var fx: dk.fx
    readonly property var catalogue: fx.catalogue || []
    readonly property var pages: dk.params ? dk.params.pages : []
    readonly property var pg: { var m = {}; for (var i = 0; i < pages.length; i++) m[pages[i].name] = { i: i, knobs: pages[i].knobs }; return m }
    readonly property bool armed: dk.mapping !== undefined && dk.mapping.bank !== undefined
    readonly property real gap: 9 * Theme.u
    readonly property color tc: Theme.track[st.track]
    readonly property var paints: ["#E4A398", "#9BC7DF", "#E8C980", "#9BC7AE", "#C6A5D5", "#E69A8F"]
    function paint(i) { return paints[i % paints.length] }
    function typeIndex(id) { for (var i = 0; i < catalogue.length; i++) if (catalogue[i].id === id) return i; return 0 }
    function modesFor(id) { var c = catalogue[typeIndex(id)]; return c && c.modes ? c.modes : [] }
    function modeIndex(slot) { var a = modesFor(slot.type); for (var i = 0; i < a.length; i++) if (a[i].id === slot.mode) return i; return 0 }
    property int detailSlot: 0

    Well {
        anchors.fill: parent
        Item {
            id: head
            x: 12 * Theme.u; y: 7 * Theme.u; width: parent.width - 24 * Theme.u; height: 42 * Theme.u
            Row { anchors.verticalCenter: parent.verticalCenter; spacing: 10 * Theme.u
                ModeGlyph { kind: "dots"; size: 26 * Theme.u; ink: Theme.lcd; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "FX"; color: Theme.lcd; font.family: Theme.sans; font.bold: true; font.pixelSize: 25 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
                Text { text: "• TRACK " + (st.track + 1) + " • " + dk.tracks[st.track].name; color: fw.tc; font.family: Theme.sans; font.bold: true; font.pixelSize: 23 * Theme.u; anchors.verticalCenter: parent.verticalCenter }
            }
        }
        Grid {
            id: rack
            x: 12 * Theme.u; y: head.y + head.height + 3 * Theme.u
            width: parent.width - 24 * Theme.u; height: parent.height - y - 13 * Theme.u
            columns: 3; rows: 2; spacing: fw.gap
            Repeater {
                model: 6
                Card {
                    id: module
                    objectName: "fxModule" + index
                    painted: true; accent: fw.paint(index); title: ""
                    width: (rack.width - 2 * fw.gap) / 3; height: (rack.height - fw.gap) / 2
                    readonly property var slot: fw.fx.slots[index]
                    readonly property string pageName: "SLOT " + (index + 1)
                    readonly property bool occupied: slot && slot.type !== "none"
                    readonly property bool on: slot && slot.on !== false
                    Rectangle { x: 8 * Theme.u; y: -16 * Theme.u; width: 37 * Theme.u; height: 29 * Theme.u; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: Theme.brassLo; border.width: Theme.u
                        Text { anchors.centerIn: parent; text: index + 1; color: Theme.creamHi; font.family: Theme.sans; font.bold: true; font.pixelSize: 18 * Theme.u } }
                    Choice { objectName: "fxTypeChoice" + index; x: 55 * Theme.u; y: -15 * Theme.u; width: parent.width - 108 * Theme.u; height: 28 * Theme.u
                        model: fw.catalogue.map(function(c) { return c.label.toUpperCase() }); current: fw.typeIndex(module.slot.type); fontSize: 13 * Theme.u
                        onPicked: (i) => fw.call("deskFxType", [index, fw.catalogue[i].id]) }
                    PowerLamp { objectName: "fxPower" + index; x: parent.width - 38 * Theme.u; y: -12 * Theme.u; on: module.occupied && module.on; enabled: module.occupied; opacity: module.occupied ? 1 : 0.4
                        onClicked: fw.call("deskFxPower", [index]) }
                    Rectangle { x: 9 * Theme.u; y: 18 * Theme.u; width: parent.width - 18 * Theme.u; height: parent.height * 0.43; radius: 5 * Theme.u; color: Theme.petrolDeep; border.color: Theme.darker(module.accent, 0.42); border.width: 2 * Theme.u; opacity: module.on ? 1 : 0.4
                        FxViz { visible: module.occupied; anchors.fill: parent; anchors.margins: 5 * Theme.u; type: module.slot.type; mode: module.slot.mode; names: module.slot.params; vals: module.slot.values; viz: module.slot.viz || []; tone: module.slot.tone; tint: Theme.lighter(module.accent, 0.12) }
                        Text { visible: !module.occupied; anchors.centerIn: parent; text: "SELECT EFFECT"; color: Theme.lcdDim; font.family: Theme.narrow; font.pixelSize: 13 * Theme.u; font.letterSpacing: 1.2 * Theme.u }
                    }
                    KnobRow { visible: module.occupied; opacity: module.on ? 1 : 0.4; lightFace: true; x: 4 * Theme.u; y: parent.height * 0.51; pg: fw.pg; page: module.pageName; mode: "FX"; slots: [2, 3, 4, 5]; tint: module.accent
                        dial: Math.min(47 * Theme.u, module.width * 0.17); armed: fw.armed; cellW: (module.width - 8 * Theme.u) / 4; onCall: (n, a) => fw.call(n, a) }
                    Choice { objectName: "fxModeChoice" + index; visible: module.occupied && fw.modesFor(module.slot.type).length > 1; x: 9 * Theme.u; y: parent.height - 33 * Theme.u; width: parent.width * 0.60; height: 25 * Theme.u
                        model: fw.modesFor(module.slot.type).map(function(c) { return c.label }); current: fw.modeIndex(module.slot); fontSize: 10 * Theme.u
                        onPicked: (i) => fw.call("deskFxMode", [index, i]) }
                    KeyButton { objectName: "fxDetail" + index; visible: module.occupied; x: parent.width - 81 * Theme.u; y: parent.height - 33 * Theme.u; width: 72 * Theme.u; height: 25 * Theme.u; dark: true; text: "DETAIL"; fontSize: 9 * Theme.u
                        onClicked: { fw.detailSlot = index; fw.call("deskFxSelect", [index]); details.open() } }
                }
            }
        }
    }

    Popup {
        id: details
        parent: Overlay.overlay
        width: Math.min(660 * Theme.u, Overlay.overlay.width - 20 * Theme.u); height: 248 * Theme.u
        x: (Overlay.overlay.width - width) / 2; y: (Overlay.overlay.height - height) / 2
        padding: 12 * Theme.u
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        background: Rectangle { color: Theme.cream; radius: 7 * Theme.u; border.color: Theme.brassLo; border.width: 2 * Theme.u }
        contentItem: Item {
            Text { x: 4 * Theme.u; y: 3 * Theme.u; text: "SLOT " + (fw.detailSlot + 1) + "  ·  " + fw.fx.slots[fw.detailSlot].label; color: Theme.ink; font.family: Theme.sans; font.bold: true; font.pixelSize: 18 * Theme.u }
            KnobRow { lightFace: true; x: 4 * Theme.u; y: 39 * Theme.u; pg: fw.pg; page: "SLOT " + (fw.detailSlot + 1); mode: "FX"; slots: [2, 3, 4, 5, 6, 7]
                tint: fw.paint(fw.detailSlot); dial: 45 * Theme.u; armed: fw.armed; cellW: (parent.width - 8 * Theme.u) / 6; onCall: (n, a) => fw.call(n, a) }
            KnobRow { visible: fw.fx.slots[fw.detailSlot].hasB; lightFace: true; x: 4 * Theme.u; y: 119 * Theme.u; pg: fw.pg; page: "SLOT " + (fw.detailSlot + 1) + " B"; mode: "FX"; slots: [2, 3, 4, 5, 6, 7]
                tint: fw.paint(fw.detailSlot); dial: 42 * Theme.u; armed: fw.armed; cellW: (parent.width - 8 * Theme.u) / 6; onCall: (n, a) => fw.call(n, a) }
            KeyButton { visible: fw.fx.slots[fw.detailSlot].type === "delay" && fw.fx.slots[fw.detailSlot].family; x: 4 * Theme.u; y: parent.height - 31 * Theme.u; width: 94 * Theme.u; height: 26 * Theme.u
                dark: !fw.fx.slots[fw.detailSlot].synced; active: fw.fx.slots[fw.detailSlot].synced; text: fw.fx.slots[fw.detailSlot].synced ? "SYNC ON" : "SYNC OFF"; fontSize: 9 * Theme.u
                onClicked: fw.call("deskFxSync", [fw.detailSlot]) }
            KeyButton { anchors.right: parent.right; y: parent.height - 31 * Theme.u; width: 80 * Theme.u; height: 26 * Theme.u; dark: true; text: "CLOSE"; fontSize: 9 * Theme.u; onClicked: details.close() }
        }
    }
}
