import QtQuick

// Concealed lamps feed one opal light guide. Static shared diffusion textures;
// only stored excitation changes. No connection to audio or gesture timing.
Item {
    id: optics
    readonly property int cellCount: 32
    property real position: 0.5
    property bool touching: false
    property bool animating: false
    property double lastTime: 0
    property double lastMotionTime: 0
    property var levels: blank()       // incandescent / electrical response
    property var stores: blank()       // phosphor energy in the opal material
    property var charges: blank()      // accepted musical event energy
    property var blooms: blank()       // gradual response to that energy

    function blank() { return Array(cellCount).fill(0) }
    function clamp(y) { return Math.max(0, Math.min(1, y)) }
    function weight(i, y, spread) {
        var distance = (i + 0.5) - y * cellCount
        return Math.exp(-0.5 * distance * distance / (spread * spread))
    }
    function target(i) {
        if (!touching) return 0
        // Shared optical paths soften chamber boundaries before the diffuser.
        return 0.84 * weight(i, position, 1.03)
                + 0.08 * weight(i - 1, position, 1.03)
                + 0.08 * weight(i + 1, position, 1.03)
    }
    function response(value, desired, dt, rise, fall) {
        var next = desired + (value - desired) * Math.exp(-dt / (desired > value ? rise : fall))
        if (Math.abs(next - desired) < 0.0015) next = desired
        return next < 0.002 ? 0 : next
    }
    function wake() {
        if (!animating) lastTime = Date.now()
        animating = true
    }
    function begin(x, y) {
        touching = true; position = clamp(y)
        lastMotionTime = Date.now()
        wake()
        // Contact charges immediately. Retouch retains residual energy.
        update(0.012)
    }
    function follow(x, y) {
        var nextPosition = clamp(y)
        var distance = Math.abs(nextPosition - position)
        var now = Date.now()
        if (touching && distance > 0.002) {
            // Deposit the small amount of energy carried through the guide
            // between pointer samples. Fast input must not leave isolated dots.
            var dwell = Math.min(0.032, Math.max(0.001, (now - lastMotionTime) / 1000))
            var deposit = 1 - Math.exp(-dwell / (0.030 * Math.max(1, distance * cellCount)))
            var passed = levels.slice()
            for (var i = 0; i < cellCount; ++i) {
                var point = (i + 0.5) / cellCount
                var nearest = Math.max(Math.min(position, nextPosition), Math.min(Math.max(position, nextPosition), point))
                passed[i] = Math.min(1, passed[i] + (1 - passed[i]) * deposit * weight(i, nearest, 1.03))
            }
            levels = passed
        }
        position = nextPosition; lastMotionTime = now; wake()
    }
    function note(degree) {
        if (!touching) return
        var next = charges.slice()
        for (var i = 0; i < cellCount; ++i)
            next[i] = Math.min(1, next[i] + weight(i, clamp(1 - degree / 20), 1.16) * 0.92)
        charges = next
        wake()
    }
    function release() { touching = false; wake() }
    function update(dt) {
        var light = [], stored = [], charge = [], bloom = [], unsettled = false
        for (var i = 0; i < cellCount; ++i) {
            // Fixed component tolerances; no random flicker or drift.
            var tolerance = 1 + 0.035 * Math.sin(i * 2.17)
            var desired = target(i)
            var lamp = response(levels[i], desired, dt, 0.030 * tolerance, 0.078 * tolerance)
            var event = response(blooms[i], charges[i], dt, 0.026, 0.085)
            var energy = charges[i] * Math.exp(-dt / 0.074)
            if (energy < 0.002) energy = 0
            var neighbor = (levels[Math.max(0, i - 1)] + levels[Math.min(cellCount - 1, i + 1)]) / 2
            var reserveTarget = Math.min(1, 0.86 * lamp + 0.14 * neighbor + 0.26 * event)
            var reserve = response(stores[i], reserveTarget, dt, 0.060, 0.105 * tolerance)
            light.push(lamp); stored.push(reserve); charge.push(energy); bloom.push(event)
            if (Math.abs(lamp - desired) > 0.0015 || Math.abs(reserve - reserveTarget) > 0.0015
                    || energy > 0 || event > 0) unsettled = true
        }
        levels = light; stores = stored; charges = charge; blooms = bloom
        // Held contact becomes steady. Dormant and settled states cost no frames.
        animating = unsettled
    }
    Timer {
        interval: 16; repeat: true; running: optics.animating
        onTriggered: {
            var now = Date.now()
            optics.update(Math.max(0.001, (now - optics.lastTime) / 1000))
            optics.lastTime = now
        }
    }
    Repeater {
        model: optics.cellCount
        delegate: Item {
            required property int index
            readonly property real lamp: optics.levels[index] || 0
            readonly property real reserve: optics.stores[index] || 0
            readonly property real bloom: optics.blooms[index] || 0
            readonly property real emission: Math.min(1, 0.78 * Math.pow(lamp, 1.45) + 0.42 * reserve + 0.32 * bloom)
            x: 0; y: (index + 0.5) * optics.height / optics.cellCount
            width: optics.width; height: optics.height / optics.cellCount
            // Wide overlapping opal diffusion conceals the discrete feed points.
            Image {
                x: 0; y: -height / 2
                width: parent.width; height: parent.height * 4.8
                source: "optics/opal.svg"
                sourceSize.width: 160; sourceSize.height: 200
                opacity: parent.emission
            }
        }
    }
    // The hot transmitted component lies inside the same guide. Compositing
    // all diffusion first prevents the next feed's tint from burying this core.
    Repeater {
        model: optics.cellCount
        delegate: Item {
            required property int index
            readonly property real lamp: optics.levels[index] || 0
            readonly property real bloom: optics.blooms[index] || 0
            readonly property real emission: Math.min(1, lamp + (optics.stores[index] || 0) * 0.3 + bloom)
            x: 0; y: (index + 0.5) * optics.height / optics.cellCount
            width: optics.width; height: optics.height / optics.cellCount
            Image {
                x: parent.width * 0.04; y: -height / 2
                width: parent.width * 0.92; height: parent.height * (3.1 + 0.5 * parent.bloom)
                source: "optics/ivory.svg"
                sourceSize.width: 160; sourceSize.height: 200
                // Hot emission dies before the seafoam stored in the guide.
                opacity: Math.min(0.98, 0.98 * Math.pow(parent.lamp, 1.8) + 0.70 * Math.pow(parent.bloom, 1.4))
            }
            // Buried septa appear only in transmitted light. They interrupt a
            // small part of the guide, never outline individual lit cells.
            Rectangle {
                x: parent.width * (parent.index % 2 ? 0.16 : 0.59)
                y: parent.height * 0.46
                width: parent.width * 0.23; height: Math.max(2, optics.width / 24)
                rotation: -7; opacity: parent.emission * 0.22
                gradient: Gradient {
                    GradientStop { position: 0; color: "#00071B1B" }
                    GradientStop { position: 0.5; color: "#A0071B1B" }
                    GradientStop { position: 1; color: "#00071B1B" }
                }
            }
        }
    }
    // Continuous absorbing edges, sharper than the buried illumination.
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0; color: "#F5030B0C" }
            GradientStop { position: 0.08; color: "#C8030B0C" }
            GradientStop { position: 0.24; color: "#42030B0C" }
            GradientStop { position: 0.46; color: "#0C030B0C" }
            GradientStop { position: 0.64; color: "#16030B0C" }
            GradientStop { position: 0.86; color: "#A8030B0C" }
            GradientStop { position: 1; color: "#F5030B0C" }
        }
    }
}
