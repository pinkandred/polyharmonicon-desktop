import QtQuick

// The grain cloud: a picture of what the granular parameters do to the sound. Grains are born around the read position
// (SPRAY = how far from it), at the DENSITY rate, live for the GRAIN size, and are scattered in pitch by PITCH; JITTER
// loosens their timing. It is a parameter-driven illustration, not a tap on the audio thread — the dots are the statistics
// of the settings, so turning a knob changes the cloud you see exactly as it changes the texture you hear.
Item {
    id: cld
    property real position: 0.5      // 0…1 read position in the source
    property real size: 40           // GRAIN 0…100
    property real density: 50        // DENS 0…100
    property real spray: 10          // 0…100
    property real jitter: 0          // 0…100
    property real pitch: 10          // PITCH scatter 0…100
    property color hue: Theme.track[3]
    property color warm: Theme.track[1]
    property bool running: true
    property var grains: []
    Rectangle { anchors.fill: parent; radius: 4 * Theme.u; color: Theme.petrolDeep; border.color: "#031012"; border.width: Theme.u }
    Canvas {
        id: cv
        anchors.fill: parent
        onPaint: {
            var g = getContext("2d"); g.reset()
            var W = width, H = height
            
            // read-position guide
            var px = cld.position * W
            var gr = g.createLinearGradient(px - 40, 0, px + 40, 0)
            gr.addColorStop(0, "rgba(255,226,168,0)"); gr.addColorStop(0.5, "rgba(255,226,168,0.10)"); gr.addColorStop(1, "rgba(255,226,168,0)")
            g.fillStyle = gr; g.fillRect(px - 40, 0, 80, H)
            var list = cld.grains
            for (var i = 0; i < list.length; i++) {
                var q = list[i], life = q.age / q.life
                var a = Math.sin(Math.PI * Math.min(1, life)) * q.bright          // hann-ish fade
                var r = q.r * (0.7 + 0.5 * Math.sin(Math.PI * life))
                var col = q.warm ? cld.warm : cld.hue
                var c = Qt.color(col)
                var rg = g.createRadialGradient(q.x, q.y, 0, q.x, q.y, r * 2.2)
                rg.addColorStop(0, Qt.rgba(c.r, c.g, c.b, a)); rg.addColorStop(1, Qt.rgba(c.r, c.g, c.b, 0))
                g.fillStyle = rg; g.beginPath(); g.arc(q.x, q.y, r * 2.2, 0, 6.2832); g.fill()
                g.fillStyle = Qt.rgba(1, 1, 1, a * 0.7); g.beginPath(); g.arc(q.x, q.y, Math.max(0.8, r * 0.35), 0, 6.2832); g.fill()
            }
        }
    }
    Timer {
        interval: 33; repeat: true; running: cld.running && cld.visible
        property real carry: 0
        onTriggered: {
            var W = cv.width, H = cv.height, list = cld.grains, dt = interval / 1000
            for (var i = list.length - 1; i >= 0; i--) { list[i].age += dt; list[i].y += list[i].vy * dt; if (list[i].age >= list[i].life) list.splice(i, 1) }
            // grains per second follows density (10…1000 Hz in the engine): show a readable fraction of them
            var perSec = 8 + Math.pow(cld.density / 100, 1.6) * 260
            carry += perSec * dt
            var lifeS = 0.05 + cld.size / 100 * 0.6
            while (carry >= 1 && list.length < 420) {
                carry -= 1
                var sp = (cld.spray / 100) * 0.55 + 0.02
                var x = (cld.position + (Math.random() * 2 - 1) * sp) * W
                x = Math.max(4, Math.min(W - 4, x))
                var ps = cld.pitch / 100
                var y = H * 0.5 + (Math.random() * 2 - 1) * H * (0.06 + 0.40 * ps)
                var jit = cld.jitter / 100
                list.push({ x: x, y: y, vy: (Math.random() * 2 - 1) * 8, age: -Math.random() * jit * 0.12, life: lifeS * (0.8 + Math.random() * 0.4),
                            r: (3 + cld.size / 100 * 9) * (0.7 + Math.random() * 0.6) * Theme.u, bright: 0.55 + Math.random() * 0.45, warm: Math.random() < 0.28 })
            }
            cv.requestPaint()
        }
    }
}
