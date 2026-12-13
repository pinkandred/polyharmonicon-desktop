import QtQuick


// Six-port flange with independent hub motion and a stationary highlight.

Item {
    id: r
    property real size: 90 * Theme.u
    property bool spinning: false
    property real speed: 1
    property real angle: 0
    property real velocity: spinning ? speed : 0
    width: size; height: size
    Behavior on velocity { NumberAnimation { duration: r.spinning ? 180 : 260; easing.type: Easing.OutQuad } }
    FrameAnimation {
        running: r.visible && (r.spinning || r.velocity > 0.001)
        onTriggered: r.angle = (r.angle + Math.min(frameTime, 0.05) * 100 * r.velocity) % 360
    }
    Rectangle { anchors.centerIn: parent; anchors.verticalCenterOffset: 4*Theme.u; width: r.size*0.89; height: width; radius: width/2; color: "#AE0E0B16" }
    Rectangle {
        id: sprite
        objectName: "reelSprite"; anchors.centerIn: parent
        width: r.size*0.87; height: width; radius: width/2; rotation: r.angle
        color: Theme.finish.reel; border.width: 2*Theme.u; border.color: Theme.darker(Theme.finish.reel,0.22)
        Rectangle { anchors.fill: parent; anchors.margins: 5*Theme.u; radius: width/2; color: "transparent"; border.color: Theme.darker(Theme.finish.reel,0.28) }
        Repeater { model: 6
            Item { anchors.fill: parent; rotation: index*60
                Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: parent.height*0.11; width: parent.width*0.22; height: width; radius: width/2; color: Theme.petrolDeep; border.color: "#A499B9"; border.width: Theme.u }
            }
        }
        Rectangle { anchors.centerIn: parent; width: parent.width*0.29; height: width; radius: width/2; color: Theme.petrol
            Rectangle { anchors.centerIn: parent; width: parent.width*0.61; height: width; radius: width/2; color: Theme.amber
                Rectangle { anchors.centerIn: parent; width: parent.width*0.6; height: 2*Theme.u; color: Theme.ink }
            }
        }
    }
    // Static edge reflection above the turning flange.
    Rectangle {
        anchors.centerIn: parent; width: r.size*0.86; height: width; radius: width/2
        color: "transparent"; border.width: 1.5*Theme.u; border.color: "#AAFFFFFF"
    }
    // fixed lighting over the turning metal (the brushed highlight does not travel with the spokes)
    Rectangle { anchors.centerIn: parent; width: size * 0.87; height: width; radius: width / 2
        gradient: Gradient {
            GradientStop { position: 0; color: "#22FFFFE0" }
            GradientStop { position: 0.45; color: "#00FFFFE0" }
            GradientStop { position: 1; color: "#47342145" }
        }
    }
}
