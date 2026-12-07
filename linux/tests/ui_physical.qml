import QtQuick
import QtQuick.Window
import "../ui" as UI

// Focused visual mechanics proof; no bridge, musical state or DSP is changed by this harness.
Window {
    id: test
    visible: true; width: 730; height: 620
    color: "#163830"
    property int phase: 0
    property int failures: 0
    property real heldAngle: 0
    property real oneSpeed: 0
    property real meterHigh: 0
    property real heldTravel: 0
    // Supply a continuous frame clock for the offscreen GPU harness, including idle phases.
    // This isolates the mechanics assertions from the offscreen renderer's idle scheduling.
    property real frameClock: 0
    FrameAnimation { running: true; onTriggered: test.frameClock += frameTime }
    function check(name, okay) {
        console.log((okay ? "ok   " : "FAIL ") + name)
        if (!okay) failures++
    }
    function find(item, name) {
        if (item.objectName === name) return item
        for (var i = 0; i < item.children.length; i++) {
            var hit = find(item.children[i], name)
            if (hit) return hit
        }
        return null
    }
    function tapeVisible() {
        return ["sr1TapeL", "sr1TapeR", "sr1TapeHead"].every(function(name) {
            var run = test.find(tape, name)
            var material = run && test.find(run, "sr1TapeMaterial")
            return run && run.visible && run.width > 0 && run.height > 0 && material && material.status === Image.Ready
        })
    }
    property QtObject machine: QtObject {
        property bool on: false
        property bool rec: false
        property int speed: 15
        property real drive: 0.4
    }
    UI.TapePanel { id: tape; x: 450; y: 10; width: 250; height: 600
        st: ({desk: {tape: test.machine}})
        meters: [0,0,0,0,0,0,0,0,meter.level,meter.level,0]
    }
    UI.Reel { id: reel; x: 20; y: 20; size: 110 }
    UI.HardwareKnob { id: knob; x: 170; y: 30; width: 64; height: 64; value: 0.5 }
    UI.KeyButton { id: cap; x: 270; y: 30; width: 60; height: 44; physical: true; text: "KEY" }
    UI.KeyButton { id: legacy; x: 350; y: 30; width: 60; height: 44; text: "MENU" }
    UI.VuMeter { id: meter; x: 170; y: 150; width: 130; height: 125 }
    Timer {
        id: tick
        interval: 1200; repeat: true; running: true
        onTriggered: {
            switch (test.phase++) {
            case 0:
                test.check("idle reel and silent meter stay still", reel.angle === 0 && meter.needle === 0)
                test.check("menu key retains original opt-out", !legacy.physical && legacy.dip === 0)
                test.check("idle SR-1 deck is its own fixed layer, reels are separate sprites", test.find(tape, "sr1Deck").visible && test.find(tape, "sr1ReelL").visible && test.find(tape, "sr1ReelR").visible)
                var left = test.find(tape, "sr1ReelL"), right = test.find(tape, "sr1ReelR"), deck = test.find(tape, "sr1Deck")
                test.check("smaller reel canvases have a clear gap within the deck", left.x >= 0 && right.x + right.width <= deck.width && right.x - left.x - left.width >= deck.width * 0.05)
                test.check("SR-1 loads the actual supplied reel assets", String(left.source).endsWith("sr1-supplied-reel-left.png") && String(right.source).endsWith("sr1-supplied-reel-right.png") && test.find(left, "reelSprite").status === Image.Ready && test.find(right, "reelSprite").status === Image.Ready)
                test.check("idle tape material is loaded along all three runs", test.tapeVisible())
                reel.spinning = true; test.machine.on = true; knob.value = 1; cap.active = true; meter.level = 0.125893
                interval = 80; break
            case 1:
                test.check("knob reaches mapped mechanical position", Math.abs(knob.angle - 135) < 0.01)
                test.check("latched key depresses into its socket", Math.abs(cap.dip - 1.5 * UI.Theme.u) < 0.01)
                test.check("VU responds gradually to real level input", meter.needle > 0 && meter.needle < meter.target)
                interval = 350; break
            case 2:
                test.check("running reel rotates", reel.angle > 15)
                test.check("assembled SR-1 reels rotate", test.find(tape, "sr1ReelL").angle > 15 && test.find(tape, "sr1ReelR").angle > 10)
                test.check("tape remains visible while SR-1 is running", test.tapeVisible())
                test.check("assembled SR-1 meters use incoming levels", test.find(tape, "sr1VuL").needle > 0.5 && test.find(tape, "sr1VuR").needle > 0.5)
                test.check("VU settles near calibrated level", Math.abs(meter.needle - meter.target) < 0.04)
                test.heldAngle = reel.angle; interval = 250; break
            case 3:
                test.oneSpeed = (reel.angle - test.heldAngle + 360) % 360
                test.check("15 IPS steady mechanical rate", test.oneSpeed > 20 && test.oneSpeed < 30)
                reel.speed = 2; test.machine.speed = 30; interval = 250; break
            case 4:
                test.heldAngle = reel.angle; interval = 250; break
            case 5:
                var twoSpeed = (reel.angle - test.heldAngle + 360) % 360
                test.check("30 IPS doubles the reel rate", twoSpeed > test.oneSpeed * 1.7 && twoSpeed < test.oneSpeed * 2.3)
                reel.spinning = false; test.machine.on = false; test.meterHigh = meter.needle; meter.level = 0; cap.active = false
                interval = 80; break
            case 6:
                test.check("needle has mechanical release", meter.needle > 0 && meter.needle < test.meterHigh)
                test.check("unlatched key releases", cap.dip < 0.01)
                interval = 400; break
            case 7:
                test.heldAngle = reel.angle; interval = 150; break
                test.heldAngle = reel.angle; interval = 150; break
            case 8:
                test.check("reel stops without snapping to zero", Math.abs(reel.angle - test.heldAngle) < 0.01 && reel.angle > 1)
                test.check("silence returns VU to rest", meter.needle < 0.015)
                test.check("tape remains visible after stopping SR-1", test.tapeVisible())
                reel.spinning = true; interval = 20; break
            case 9:
                test.check("reel restarts from retained orientation", ((reel.angle - test.heldAngle + 360) % 360) < 6)
                console.log(test.failures ? "FAILED physical components" : "ALL OK physical components")
                Qt.exit(test.failures ? 1 : 0)
            }
        }
    }
}
