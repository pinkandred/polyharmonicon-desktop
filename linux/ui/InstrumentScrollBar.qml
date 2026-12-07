import QtQuick
import QtQuick.Controls

// A visible ivory travel indicator for recessed parameter / chain wells.
ScrollBar {
    id: bar
    policy: ScrollBar.AsNeeded
    active: true
    opacity: size < 0.999 ? 1 : 0
    implicitWidth: 8 * Theme.u
    background: Rectangle { radius: 3 * Theme.u; color: "#041719"; border.color: "#284440" }
    contentItem: Rectangle { implicitWidth: 6 * Theme.u; radius: 2 * Theme.u
        color: bar.pressed ? Theme.creamHi : Theme.mix(Theme.creamLo, Theme.screenDim, 0.35)
        border.color: "#041719"; border.width: Theme.u }
}
