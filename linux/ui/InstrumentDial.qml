import QtQuick

// Fixed lighting, stationary engraved scale, rotating ivory index on a petrol phenolic cap.
Item {
    id: dial
    property real value: 0
    property color accent: Theme.creamLo
    property bool depressed: false
    Canvas {
        anchors.fill: parent
        onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
        onPaint: {
            var g = getContext('2d'); g.reset(); var r = width * 0.47, c = width / 2
            g.strokeStyle = Theme.alpha(dial.accent, 0.60); g.lineWidth = Math.max(0.7, Theme.u)
            for (var i = 0; i <= 10; ++i) {
                var a = (-135 + i * 27) * Math.PI / 180, rr = r - (i % 5 === 0 ? 3 : 1.7) * Theme.u
                g.beginPath(); g.moveTo(c + Math.sin(a) * rr, c - Math.cos(a) * rr)
                g.lineTo(c + Math.sin(a) * r, c - Math.cos(a) * r); g.stroke()
            }
        }
    }
    Rectangle { x: parent.width * 0.13; y: parent.height * 0.17; width: parent.width * 0.78; height: width; radius: width / 2; color: '#88000000' }
    Rectangle {
        anchors.centerIn: parent; width: parent.width * 0.79; height: width; radius: width / 2
        gradient: Gradient { GradientStop { position: 0; color: '#C2B28C' } GradientStop { position: 0.48; color: '#655B45' } GradientStop { position: 1; color: '#A69368' } }
        border.color: '#030E0E'; border.width: Theme.u
        Rectangle {
            anchors.centerIn: parent; width: parent.width - 4 * Theme.u; height: width; radius: width / 2
            gradient: Gradient { GradientStop { position: 0; color: dial.depressed ? '#193B3B' : '#355351' } GradientStop { position: 0.45; color: '#183334' } GradientStop { position: 1; color: '#081B1D' } }
            border.color: '#041415'; border.width: Theme.u
            Rectangle { anchors.fill: parent; anchors.margins: 1.8 * Theme.u; radius: width / 2; color: 'transparent'; border.color: '#254342'; border.width: 0.6 * Theme.u }
            Item { anchors.fill: parent; rotation: -135 + Math.max(0, Math.min(1, dial.value)) * 270
                Rectangle { anchors.horizontalCenter: parent.horizontalCenter; y: 2 * Theme.u; width: Math.max(1.2, 1.6 * Theme.u); height: parent.height * 0.34; radius: width / 2; color: '#E9E1C5' }
            }
        }
    }
}
