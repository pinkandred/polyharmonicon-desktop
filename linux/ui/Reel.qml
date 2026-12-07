import QtQuick

// A supplied gold three-spoke reel (assets/physical/sr1-reel-gold.png) turning in a fixed deck recess. The sprite is a square image of
// the full reel (hub included) whose geometric centre is the exact centre of the file, so it spins about its own axis without wobble;
// the recess, contact shadow and the studio lighting are separate fixed layers that never rotate.
Item {
    id: r
    property real size: 90 * Theme.u
    property bool spinning: false
    property real speed: 1
    property real angle: 0
    property real velocity: spinning ? speed : 0
    property url source: "assets/physical/sr1-reel-gold.png"
    property bool plain: false                       // a sprite with its own baked lighting and rim (the reference reels): only a soft shadow under it
    property real pack: 0.86                       // (kept for callers: the tape pack is part of the artwork now)
    width: size; height: size
    Behavior on velocity { NumberAnimation { duration: r.spinning ? 180 : 260; easing.type: Easing.OutQuad } }
    FrameAnimation {
        running: r.visible && (r.spinning || r.velocity > 0.001)
        onTriggered: r.angle = (r.angle + Math.min(frameTime, 0.05) * 100 * r.velocity) % 360
    }
    // contact shadow + the dark well the reel sits in (fixed)
    Rectangle { x: size * 0.012; y: size * 0.05; width: size * 1.0; height: width; radius: width / 2; color: r.plain ? "#40010804" : "#55020805" }
    Rectangle { visible: !r.plain; anchors.centerIn: parent; width: size * 1.012; height: width; radius: width / 2; color: "#0A140F"; border.color: "#6D5C36"; border.width: Math.max(0.6, Theme.u * 0.6) }
    // the reel itself: its own item, centred, rotated about its centre
    Image {
        id: sprite
        objectName: "reelSprite"
        anchors.centerIn: parent; width: r.plain ? size : size * 0.985; height: width
        source: r.source; mipmap: true; smooth: true; antialiasing: true
        transformOrigin: Item.Center
        rotation: r.angle
    }
    // fixed lighting over the turning metal (the brushed highlight does not travel with the spokes)
    Rectangle { visible: !r.plain; anchors.centerIn: parent; width: size * 0.97; height: width; radius: width / 2
        gradient: Gradient {
            GradientStop { position: 0; color: "#22FFFFE0" }
            GradientStop { position: 0.45; color: "#00FFFFE0" }
            GradientStop { position: 1; color: "#26040A05" }
        }
    }
}
