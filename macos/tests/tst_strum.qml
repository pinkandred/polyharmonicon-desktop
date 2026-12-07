import QtQuick
import QtTest
import "../ui"

TestCase {
    name: "StrumOptics"
    width: 72; height: 520
    when: windowShown
    StrumOpticalCells { id: material; width: 67; height: 500 }
    function peak(a) { return Math.max.apply(null, a) }
    function indexOfPeak(a) { return a.indexOf(peak(a)) }
    function cleanup() {
        material.release()
        tryCompare(material, "animating", false, 1400)
        compare(peak(material.levels), 0)
        compare(peak(material.stores), 0)
        compare(peak(material.blooms), 0)
        compare(peak(material.charges), 0)
    }
    function test_contactAndStoredDecay() {
        compare(material.animating, false)
        material.begin(0.5, 0.5)
        verify(peak(material.levels) > 0, "contact charges before a timer frame")
        wait(80)
        verify(peak(material.levels) > 0.75, "strong local excitation")
        tryCompare(material, "animating", false, 700)
        verify(Math.abs(material.levels[15] - material.levels[16]) < 0.002)
        verify(material.levels[13] < material.levels[15] * 0.15, "activity stays local")
        var stationary = JSON.stringify(material.stores)
        wait(100)
        compare(JSON.stringify(material.stores), stationary, "no decorative animation")
        material.release(); wait(110)
        verify(peak(material.stores) > peak(material.levels), "material outlives lamp heat")
        verify(peak(material.stores) > 0.15)
        verify(peak(material.levels) < 0.35)
    }
    function test_travelAndReversal() {
        material.begin(0.5, 0.25); wait(350)
        var old = peak(material.stores)
        material.follow(0.5, 0.28); wait(64)
        verify(indexOfPeak(material.levels) >= 8, "continuous position across feed points")
        material.follow(0.5, 0.75); wait(48)
        verify(material.stores[8] > old * 0.35, "short stored wake")
        verify(material.levels[23] > 0.6, "new position follows promptly")
        material.follow(0.5, 0.25); wait(48)
        verify(material.levels[23] > 0.25, "reversal overlaps dying and new excitation")
        verify(material.levels[7] > 0.6)
        verify(peak(material.levels) <= 1)
    }
    function test_noteBloom() {
        material.begin(0.5, 0.25)
        tryCompare(material, "animating", false, 800)
        var positional = JSON.stringify(material.levels)
        material.note(15)
        verify(peak(material.charges) > 0.8)
        compare(peak(material.blooms), 0, "event stores energy before emitting light")
        wait(32)
        verify(peak(material.blooms) > 0.25, "articulation blooms into the material")
        compare(JSON.stringify(material.levels), positional, "notes do not move touch excitation")
        wait(200)
        verify(peak(material.blooms) < 0.22, "musical event has a short tail")
        tryCompare(material, "animating", false, 1100)
        compare(peak(material.blooms), 0)
    }
    function test_repeatedAndRetouch() {
        material.begin(0.5, 0.2); wait(150)
        material.release(); wait(24)
        var residual = material.stores[6]
        material.begin(0.5, 0.8)
        verify(material.stores[6] >= residual * 0.85, "retouch preserves material energy")
        for (var i = 0; i < 12; ++i) {
            material.follow(0.5, i % 2 ? 0.15 : 0.85)
            material.note(i); wait(16)
            verify(peak(material.levels) <= 1)
            verify(peak(material.stores) <= 1)
            verify(peak(material.charges) <= 1, "repeated excitation saturates")
            verify(peak(material.blooms) <= 1)
        }
        material.release()
        var charge = JSON.stringify(material.charges)
        material.note(10)
        compare(JSON.stringify(material.charges), charge, "released strip receives no new event energy")
    }
    function test_edges() {
        material.begin(0.1, -0.2); wait(120)
        compare(material.position, 0)
        compare(indexOfPeak(material.levels), 0)
        material.follow(0.9, 1.2); wait(150)
        compare(material.position, 1)
        compare(indexOfPeak(material.levels), material.cellCount - 1)
        verify(peak(material.levels) > 0.75, "ends retain strong excitation")
    }
}
