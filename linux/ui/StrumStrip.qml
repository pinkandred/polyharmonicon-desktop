import QtQuick

// A capacitive glass ribbon over an imagined flat cathode-ray chamber.
// The deflected beam follows contact; only the phosphor retains the gesture.
// Presentation state is local: no quantization, interpolation or timer drives musical calls.
Plate {
    id: sp
    property var st
    property var dk: st.desk
    signal call(string name, var args)
    radius: 8 * Theme.u

    Text { anchors.horizontalCenter: parent.horizontalCenter; y: 9 * Theme.u; text: "STRUM"; color: Theme.panelPrint; font.family: Theme.sans; font.bold: true; font.pixelSize: 15 * Theme.u; font.letterSpacing: 1.5 * Theme.u }

    Rectangle {
        id: slot
        objectName: "strumSlot"
        x: 12 * Theme.u; y: 38 * Theme.u; width: parent.width - 24 * Theme.u; height: parent.height - 38 * Theme.u - 158 * Theme.u
        radius: 5 * Theme.u; color: "#211C31"; border.color: "#594D71"; border.width: Theme.u
        clip: true

        // Machined retaining rails and an inset, unlit phosphor target. All highlights
        // belong to the glass/enclosure and stay fixed when the beam moves.
        Rectangle { x: 2 * Theme.u; y: Theme.u; width: parent.width - 4 * Theme.u; height: parent.height - 2 * Theme.u; radius: 4 * Theme.u
            gradient: Gradient { orientation: Gradient.Horizontal
                GradientStop { position: 0; color: "#827694" }
                GradientStop { position: 0.045; color: Theme.keyFace }
                GradientStop { position: 0.09; color: "#332A4A" }
                GradientStop { position: 0.18; color: Theme.petrolLo }
                GradientStop { position: 0.82; color: Theme.petrol }
                GradientStop { position: 0.94; color: "#181325" }
                GradientStop { position: 1; color: "#958BA6" }
            }
        }
        Rectangle { x: parent.width * 0.25; y: 6 * Theme.u; width: parent.width * 0.5; height: parent.height - 12 * Theme.u; radius: 14 * Theme.u
            gradient: Gradient { orientation: Gradient.Horizontal
                GradientStop { position: 0; color: Theme.studio ? Theme.petrol : "#1B3027" }
                GradientStop { position: 0.3; color: Theme.studio ? Theme.lighter(Theme.darkKey,0.09) : "#344638" }
                GradientStop { position: 0.7; color: Theme.studio ? Theme.darkKey : "#304235" }
                GradientStop { position: 1; color: Theme.studio ? Theme.petrol : "#172D24" }
            }
        }
        Canvas {
            id: field
            objectName: "strumPhosphor"
            anchors.fill: parent
            property real finger: 0.5
            property bool contact: false
            property bool alive: false
            property var charge: new Array(160).fill(0)
            property var pluck: new Array(21).fill(0)      // strum / hold: one flash per note-line crossed (display only: same 21 divisions the instrument uses)
            property int lastDeg: -1
            property bool harp: sp.dk.strip === "STRUM" || sp.dk.strip === "HOLD"
            property double lastTime: 0

            // Fixed storage and elapsed-time decay: no particles, blur passes or shader.
            // The sweep exposes intervening phosphor, never intervening musical notes.
            function decay(now) {
                var dt = Math.max(0, (now - lastTime) / 1000)
                var k = Math.exp(-dt / (Theme.studio ? 0.6 : 0.24)), kp = Math.exp(-dt / 0.3)
                for (var i = 0; i < charge.length; ++i) charge[i] *= k
                for (var j = 0; j < pluck.length; ++j) pluck[j] *= kp
                lastTime = now
            }
            function expose(a, b, strength) {
                var lo = Math.min(a, b) * (charge.length - 1)
                var hi = Math.max(a, b) * (charge.length - 1)
                for (var i = Math.max(0, Math.floor(lo) - 1); i <= Math.min(charge.length - 1, Math.ceil(hi) + 1); ++i) {
                    var d = Math.max(lo - i, i - hi, 0)
                    charge[i] = Math.max(charge[i], strength * Math.exp(-d * d * 1.8))
                }
            }
            function touch(f, began) {
                decay(Date.now())
                expose(began ? f : finger, f, 0.72)
                finger = f; contact = true; alive = true
                if (harp) { var deg = Math.round((1 - f) * 20); if (deg !== lastDeg) { if (lastDeg !== -1 || began) pluck[deg] = 1; lastDeg = deg } }
                requestPaint()
            }
            function release() {
                lastDeg = -1
                decay(Date.now())
                expose(finger, finger, 0.85)
                contact = false; alive = true
                requestPaint()
            }
            function advance() {
                decay(Date.now())
                var peak = 0
                for (var i = 0; i < charge.length; ++i) peak = Math.max(peak, charge[i])
                for (var j = 0; j < pluck.length; ++j) peak = Math.max(peak, pluck[j])
                alive = peak > 0.01
                requestPaint() // includes the final clear; no idle repaint clock
            }
            onPaint: {
                var g = getContext("2d"); g.reset()
                var u = Theme.u, w = width, h = height, T = Theme.studio
                var cx = w / 2, span = w * 0.5
                g.save(); g.beginPath(); g.rect(3 * u, 3 * u, w - 6 * u, h - 6 * u); g.clip()
                g.globalCompositeOperation = "lighter"       // light adds: overlapping glows brighten instead of stacking opaque bands
                // Smooth the stored charge over a few neighbours so no bin edge ever shows.
                var n = charge.length, sm = new Array(n)
                for (var i = 0; i < n; ++i) {
                    var acc = 0, wt = 0
                    for (var d = -4; d <= 4; ++d) { var j = i + d; if (j < 0 || j >= n) continue; var k = Math.exp(-d * d / 7); acc += charge[j] * k; wt += k }
                    sm[i] = acc / wt
                }
                // The trail is a soft vertical glow with a gaussian cross-section (wide dim halo + narrower hot core), drawn as small gradient blobs.
                var step = 1.6 * u
                for (var y = 0; y < h; y += step) {
                    var si = y / h * (n - 1), i0 = Math.floor(si), bl = si - i0
                    var e = sm[i0] * (1 - bl) + sm[Math.min(i0 + 1, n - 1)] * bl
                    if (e < 0.01) continue
                    var halo = g.createRadialGradient(cx, y, 0, cx, y, span * 0.95)
                    halo.addColorStop(0, T ? "rgba(220,250,87," + (0.16 * e) + ")" : "rgba(139,216,164," + (0.16 * e) + ")")
                    halo.addColorStop(0.5, T ? "rgba(220,250,87," + (0.055 * e) + ")" : "rgba(139,216,164," + (0.055 * e) + ")")
                    halo.addColorStop(1, "rgba(220,250,87,0)")
                    g.fillStyle = halo; g.fillRect(cx - span, y - span, span * 2, span * 2)
                    var core = g.createLinearGradient(cx - span * 0.5, 0, cx + span * 0.5, 0)
                    var hot = e * e
                    core.addColorStop(0, "rgba(120,255,235,0)")
                    core.addColorStop(0.5, "rgba(190,255,245," + (0.28 * hot) + ")")
                    core.addColorStop(1, "rgba(120,255,235,0)")
                    g.fillStyle = core; g.fillRect(cx - span * 0.5, y - step * 0.7, span, step * 1.4)
                }
                if (harp) {    // a flash on the line of every note the finger crosses: a thin glowing thread that fades out toward both sides
                    for (var q = 0; q <= 20; ++q) {
                        if (pluck[q] < 0.02) continue
                        var py = (1 - q / 20) * h
                        var thread = g.createLinearGradient(cx - span * 0.62, 0, cx + span * 0.62, 0)
                        thread.addColorStop(0, "rgba(70,248,224,0)")
                        thread.addColorStop(0.5, "rgba(210,255,248," + pluck[q] + ")")
                        thread.addColorStop(1, "rgba(70,248,224,0)")
                        g.fillStyle = thread; g.fillRect(cx - span * 0.62, py - 0.8 * u, span * 1.24, 1.6 * u)
                        var glow = g.createLinearGradient(0, py - 5 * u, 0, py + 5 * u)
                        glow.addColorStop(0, "rgba(220,250,87,0)")
                        glow.addColorStop(0.5, "rgba(220,250,87," + (0.28 * pluck[q]) + ")")
                        glow.addColorStop(1, "rgba(220,250,87,0)")
                        g.fillStyle = glow; g.fillRect(cx - span * 0.55, py - 5 * u, span * 1.1, 10 * u)
                    }
                }
                if (contact) {
                    var cy = Math.max(5 * u, Math.min(h - 5 * u, finger * h))
                    // the beam: an elongated soft ellipse (radial gradient squashed vertically), then a thin bright filament
                    g.save(); g.translate(cx, cy); g.scale(1, 0.22)
                    var bloom = g.createRadialGradient(0, 0, 0, 0, 0, span * 0.8)
                    bloom.addColorStop(0, T ? "rgba(140,255,238,0.95)" : "rgba(179,243,187,0.9)")
                    bloom.addColorStop(0.35, T ? "rgba(220,250,87,0.35)" : "rgba(130,215,159,0.3)")
                    bloom.addColorStop(1, "rgba(220,250,87,0)")
                    g.fillStyle = bloom; g.fillRect(-span, -span, span * 2, span * 2)
                    g.restore()
                    var fil = g.createLinearGradient(cx - span * 0.46, 0, cx + span * 0.46, 0)
                    fil.addColorStop(0, "rgba(242,255,252,0)"); fil.addColorStop(0.18, "rgba(242,255,252,0.95)")
                    fil.addColorStop(0.82, "rgba(242,255,252,0.95)"); fil.addColorStop(1, "rgba(242,255,252,0)")
                    g.fillStyle = fil; g.fillRect(cx - span * 0.46, cy - 0.9 * u, span * 0.92, 1.8 * u)
                }
                g.restore()
            }
        }
        Timer { interval: 16; repeat: true; running: field.alive && sp.visible
            onTriggered: field.advance() }
        Repeater {
            model: 17
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 18*Theme.u + index*(slot.height-36*Theme.u)/16-height/2
                width: (index%4===0 ? 11 : 3)*Theme.u; height: 3*Theme.u; radius: height/2
                color: index===8 ? Theme.lcd : "#B5AACA"; opacity: field.alive ? 0.18 : 0.84
            }
        }
        // Etched, unnumbered divisions are a continuous travel scale, not note buttons.
        Repeater { model: 41
            Rectangle { required property int index
                x: 8 * Theme.u; y: 7 * Theme.u + index / 40 * (slot.height - 14 * Theme.u)
                width: (index % 5 === 0 ? 6 : 3) * Theme.u; height: Theme.u
                color: index % 5 === 0 ? "#F6F3FC" : "#968EA9"
            }
        }
        Rectangle { x: parent.width * 0.21; y: 9 * Theme.u; width: 1 * Theme.u; height: parent.height - 18 * Theme.u; color: "#346F8E76" }
        Rectangle { x: parent.width * 0.77; y: 9 * Theme.u; width: 2 * Theme.u; height: parent.height - 18 * Theme.u; color: "#123F6050" }
        Rectangle { x: 5 * Theme.u; y: 2 * Theme.u; width: parent.width - 10 * Theme.u; height: 5 * Theme.u; radius: 2 * Theme.u; color: "#081411" }
        Rectangle { x: 5 * Theme.u; y: parent.height - 7 * Theme.u; width: parent.width - 10 * Theme.u; height: 5 * Theme.u; radius: 2 * Theme.u; color: "#081411" }
        MouseArea {
            id: ma
            objectName: "strumContact"
            anchors.fill: parent
            function f(m) { return Math.max(0, Math.min(1, m.y / height)) }
            onPressed: (m) => { var pos = f(m); sp.call("stripTouch", [pos, true]); field.touch(pos, true) }
            onPositionChanged: (m) => { if (pressed) { var pos = f(m); sp.call("stripTouch", [pos, false]); field.touch(pos, false) } }
            onReleased: { sp.call("stripEnd", []); field.release() }
            onCanceled: { sp.call("stripEnd", []); field.release() }
        }
    }

    // what the strip does for this track (the ENGINE group's STRIP mode) + humanize
    Column {
        anchors.horizontalCenter: parent.horizontalCenter; y: slot.y + slot.height + 8 * Theme.u; spacing: 6 * Theme.u; width: parent.width - 16 * Theme.u
        Text { anchors.horizontalCenter: parent.horizontalCenter; text: "STRIP MODE"; color: Theme.panelDetail; font.family: Theme.narrow; font.bold: true; font.pixelSize: 9.5 * Theme.u; font.letterSpacing: 1 * Theme.u }
        Choice { objectName: "stripMode"; width: parent.width; height: 30 * Theme.u; fontSize: 11 * Theme.u; cream: false; model: dk.stripOptions || []; current: dk.stripIndex || 0
            onPicked: (i) => sp.call("deskStripMode", [i]) }
        Text { visible: st.strip && st.strip.target !== undefined; anchors.horizontalCenter: parent.horizontalCenter; text: "→ TRACK " + (((st.strip && st.strip.target) || 0) + 1); color: Theme.panelDetail; font.family: Theme.narrow; font.pixelSize: 10 * Theme.u }
        Knob { anchors.horizontalCenter: parent.horizontalCenter; dial: 32 * Theme.u; tint: Theme.brassLo; value: dk.humanize / 100; defaultValue: 0
            label: "HUMANIZE"; readout: dk.humanize === 0 ? "OFF" : dk.humanize + "%"; showLabels: true; labelColor: Theme.panelDetail; readoutColor: Theme.panelPrint
            onMoved: (v) => sp.call("deskHumanize", [Math.round(v * 100)]) }
    }
}
