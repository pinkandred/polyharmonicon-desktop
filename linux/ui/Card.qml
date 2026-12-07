import QtQuick

// Bolted subassembly: an enamel identification strip over a recessed petrol working bed.
// Colour belongs to the printed assembly plate, never a wash over its instrumentation.
Item {
    id: c
    property string title: ""
    property color accent: Theme.creamLo
    property bool enamel: true
    property bool painted: false
    property real titleH: 24 * Theme.u
    default property alias content: body.data
    property alias body: body
    Rectangle { x: 0; y: 2 * Theme.u; width: c.width; height: c.height; radius: 5 * Theme.u; color: "#66000000" }
    Rectangle { anchors.fill: parent; radius: 5 * Theme.u; color: c.painted ? Theme.darker(c.accent, 0.25) : "#092426"; border.color: c.painted ? Theme.darker(c.accent, 0.5) : "#020F10"; border.width: Theme.u }
    Rectangle { anchors.fill: parent; anchors.margins: Theme.u; radius: 4 * Theme.u; color: c.painted ? c.accent : "transparent"; border.color: c.painted ? Theme.lighter(c.accent, 0.2) : "#29433F"; border.width: Theme.u }
    // studio skin: raised enamel lip: a generated bevel (light top-left, shadow bottom-right) with a transparent middle, over the painted card
    BorderImage { visible: Theme.studio && c.painted; x: 3.5 * Theme.u; y: 3.5 * Theme.u; width: (c.width - 7 * Theme.u) * 2; height: (c.height - 7 * Theme.u) * 2; scale: 0.5; transformOrigin: Item.TopLeft
        source: "assets/skin/card-bevel.png"; border { left: 42; right: 42; top: 42; bottom: 42 }
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true; opacity: 1 }
    // studio skin: brass-edged frame over the enamel (9-sliced at half scale; its middle is transparent)
    BorderImage { visible: Theme.studio; x: 0; y: 0; width: c.width * 2; height: c.height * 2; scale: 0.5; transformOrigin: Item.TopLeft
        source: "assets/skin/card-frame.png"; border { left: 22; right: 22; top: 22; bottom: 22 }
        horizontalTileMode: BorderImage.Stretch; verticalTileMode: BorderImage.Stretch; smooth: true }
    Rectangle {
        x: 2 * Theme.u; y: 2 * Theme.u; width: parent.width - 4 * Theme.u; height: c.titleH - 2 * Theme.u; radius: 3 * Theme.u
        visible: !c.painted
        gradient: Gradient {
            GradientStop { position: 0; color: c.enamel ? Theme.lighter(c.accent, 0.12) : Theme.petrol }
            GradientStop { position: 1; color: c.enamel ? Theme.darker(c.accent, 0.08) : Theme.petrolLo }
        }
        Rectangle { x: 5 * Theme.u; y: Theme.u; width: parent.width - 10 * Theme.u; height: Theme.u; color: "#35FFFFFF" }
    }
    Text { x: (Theme.studio ? 17 : 10) * Theme.u; y: (Theme.studio ? 8 : 6) * Theme.u; width: parent.width - 36 * Theme.u; elide: Text.ElideRight
        text: c.title; color: c.painted || c.enamel ? Theme.ink : Theme.screenInk; font.family: Theme.sans; font.bold: true; font.pixelSize: 11.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
    Repeater { model: c.painted ? 4 : 0
        Screw { size: 6.5 * Theme.u; turn: index + 0.7; x: index % 2 === 0 ? 4 * Theme.u : c.width - 10.5 * Theme.u; y: index < 2 ? 4 * Theme.u : c.height - 10.5 * Theme.u } }
    // studio skin: the enamel module catches the same top-left light as the plates (drawn under the contents, so screens and knobs are not tinted)
    Item { visible: Theme.studio && c.painted; anchors.fill: parent; anchors.margins: 4 * Theme.u
        Rectangle { anchors.fill: parent; radius: 3 * Theme.u; gradient: Gradient { orientation: Gradient.Vertical
            GradientStop { position: 0; color: "#22FFF4D8" } GradientStop { position: 0.4; color: "#00FFF4D8" } GradientStop { position: 1; color: "#26301E08" } } }
        Rectangle { anchors.fill: parent; radius: 3 * Theme.u; gradient: Gradient { orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#16FFF4D8" } GradientStop { position: 0.35; color: "#00FFF4D8" } GradientStop { position: 1; color: "#18301E08" } } }
        Rectangle { x: 3 * Theme.u; width: parent.width - 6 * Theme.u; height: 1.4 * Theme.u; radius: height / 2; color: "#80FFF8E4" }
        Rectangle { y: 3 * Theme.u; width: 1.2 * Theme.u; height: parent.height - 6 * Theme.u; radius: width / 2; color: "#55FFF8E4" }
        Rectangle { x: 3 * Theme.u; y: parent.height - 1.6 * Theme.u; width: parent.width - 6 * Theme.u; height: 1.6 * Theme.u; radius: height / 2; color: "#55402A10" }
    }
    // studio skin: contents sit inside the brass frame and raised lip (4 units each side) so nothing is covered or cramped against them
    Item { id: body; x: Theme.studio ? 4 * Theme.u : 0; y: c.titleH + (Theme.studio ? 6 : 4) * Theme.u; width: c.width - (Theme.studio ? 8 : 0) * Theme.u; height: c.height - y - (Theme.studio ? 3 : 0) * Theme.u }
}
