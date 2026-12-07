import QtQuick
import QtTest
import "../ui" as UI

Item {
    width: 140; height: 760
    UI.StrumStrip {
        id: strip
        width: 96; height: 723
        st: ({desk: {stripOptions: ["STRUM"], stripIndex: 0, humanize: 0}, strip: {mode: "STRUM"}})
    }
    SignalSpy { id: calls; target: strip; signalName: "call" }
    TestCase {
        name: "StrumRibbon"
        when: windowShown
        function test_performance() {
            var slot = findChild(strip, "strumSlot")
            var field = findChild(strip, "strumPhosphor")
            var input = findChild(strip, "strumContact")
            verify(!field.contact && !field.alive, "unexcited at rest")
            mousePress(slot, slot.width / 2, slot.height * 0.8)
            verify(field.contact)
            compare(calls.signalArguments[0][0], "stripTouch")
            compare(calls.signalArguments[0][1][1], true)
            fuzzyCompare(calls.signalArguments[0][1][0], 0.8, 0.003)
            var held = field.finger, count = calls.count
            wait(3500)
            compare(field.finger, held, "stationary contact does not wander")
            compare(calls.count, count, "visual clock never articulates notes")
            verify(!field.alive && field.contact, "steady beam needs no repaint clock")
            for (var i = 1; i <= 12; ++i) {
                mouseMove(slot, slot.width / 2, slot.height * (0.8 - i * 0.025), 20)
                wait(35)
            }
            fuzzyCompare(field.finger, 0.5, 0.003)
            mouseMove(slot, slot.width / 2, slot.height * 0.1, 5)
            verify(field.charge[48] > 0.1, "fast sweep exposes intervening phosphor")
            mouseMove(slot, slot.width / 2, slot.height * 0.7, 5)
            fuzzyCompare(field.finger, 0.7, 0.003, "reversal follows contact immediately")
            for (i = 1; i < calls.count; ++i) {
                compare(calls.signalArguments[i][0], "stripTouch")
                compare(calls.signalArguments[i][1][1], false)
            }
            mouseRelease(slot, slot.width / 2, slot.height * 0.7)
            verify(!field.contact && field.alive, "release blanks beam but leaves phosphor")
            compare(calls.signalArguments[calls.count - 1][0], "stripEnd")
            count = calls.count
            wait(3500)
            verify(!field.alive, "trace decays and clock stops")
            compare(calls.count, count)
            for (i = 0; i < 20; ++i) {
                mousePress(slot, slot.width / 2, slot.height * 0.3)
                mouseMove(slot, slot.width / 2, slot.height * 0.9, 1)
                mouseRelease(slot, slot.width / 2, slot.height * 0.9)
            }
            verify(field.charge.every(function(v) { return isFinite(v) && v <= 1 }), "repetition cannot accumulate unbounded brightness")
            mousePress(slot, slot.width / 2, slot.height * 0.4)
            input.canceled()
            verify(!field.contact, "cancel blanks the beam")
            compare(calls.signalArguments[calls.count - 1][0], "stripEnd")
            mouseRelease(slot, slot.width / 2, slot.height * 0.4)
            wait(3500)
            verify(!field.alive)
        }
    }
}
