import XCTest
import PHDrone
@testable import PolyharmoniconCore

/// DRONE (trackEngine 6) through the real VoicePool: silent until it has a chord, FOLLOW chords and KEYS notes sound on the
/// right track only, gate-offs and an empty chord release it to exact silence, an inactive track never renders, and every
/// knob corner stays finite and bounded. The DSP's own numbers (just intonation, voice-leading, beat rates, rise, strings,
/// parking, corners, cost, zero allocation) are pinned by linux/drone_lab (C, run by check.sh).
final class DroneTests: XCTestCase {
    private func makePool() -> VoicePool {
        let p = VoicePool()
        p.extras = PortableExtras()
        p.sampleRate = 48000
        return p
    }
    private func render(_ p: VoicePool, seconds: Double, block: Int = 256) -> (l: [Float], r: [Float]) {
        let frames = Int(seconds * 48000)
        var l = [Float](repeating: 0, count: frames), r = [Float](repeating: 0, count: frames)
        var pos = 0
        while pos < frames {
            let n = min(block, frames - pos)
            l.withUnsafeMutableBufferPointer { lp in r.withUnsafeMutableBufferPointer { rp in
                p.render(left: lp.baseAddress! + pos, right: rp.baseAddress! + pos, frames: n)
            } }
            pos += n
        }
        return (l, r)
    }
    private func peak(_ a: ArraySlice<Float>) -> Float { a.reduce(0) { max($0, abs($1)) } }
    private func peak(_ a: [Float]) -> Float { peak(a[...]) }
    private func rms(_ a: ArraySlice<Float>) -> Float { a.isEmpty ? 0 : (a.reduce(0) { $0 + $1 * $1 } / Float(a.count)).squareRoot() }
    private func config(track t: Int, keys: Bool = false, _ edit: (inout DroneSettings) -> Void = { _ in }) -> [DroneConfig] {
        var cfg = [DroneConfig](repeating: DroneConfig(), count: phTrackCount)
        cfg[t].active = true; cfg[t].keys = keys
        var s = DroneSettings(); s.attack = 0.1; s.release = 0.1; edit(&s)
        cfg[t].settings = s
        return cfg
    }
    private let cMajor = DroneChord(midi: [48, 52, 55, 60], root: 0)

    func testMapsMatchTheCore() {
        XCTAssertEqual(DroneMaps.beatStep(0), 0)
        XCTAssertEqual(DroneMaps.beatStep(1), 5)
        XCTAssertEqual(DroneMaps.beatLabels.count, 6)
        XCTAssertEqual(DroneMaps.cutHz(0), 40, accuracy: 0.01)
        XCTAssertEqual(DroneMaps.cutHz(1), 40 * 512, accuracy: 1)
        XCTAssertLessThan(DroneMaps.glideSeconds(0), DroneMaps.glideSeconds(1))
        XCTAssertLessThan(DroneMaps.attackSeconds(0), DroneMaps.attackSeconds(1))
        XCTAssertLessThan(DroneMaps.releaseSeconds(0), DroneMaps.releaseSeconds(1))
    }

    func testChordHoldsAtMostEightNotes() {
        let c = DroneChord(midi: (0..<12).map { 48 + Double($0) }, root: 0)
        XCTAssertEqual(c.count, 8)
        var d = DroneChord(); d.append(.nan); XCTAssertEqual(d.count, 0, "a NaN pitch is refused")
    }

    func testSilentUntilItHasAChord() {
        let p = makePool()
        p.setDrone(config(track: 2))
        XCTAssertLessThan(peak(render(p, seconds: 0.5).l), 1e-7, "an active drone with no chord is silent")
    }

    func testFollowChordSoundsOnItsOwnTrack() {
        let p = makePool()
        p.setDrone(config(track: 10))
        p.droneEvent(.droneChord(track: 10, chord: cMajor, climb: 0))
        let o = render(p, seconds: 1.5)
        XCTAssertGreaterThan(peak(o.l[48000...]), 0.01, "the drone sounds")
        XCTAssertGreaterThan(p.meterTracks[10], 0.005)
        for t in 0..<phTrackCount where t != 10 { XCTAssertLessThan(p.meterTracks[t], 1e-6, "only track 11 meters") }
        XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite })
    }

    func testEmptyChordReleasesToSilence() {
        let p = makePool()
        p.setDrone(config(track: 0))
        p.droneEvent(.droneChord(track: 0, chord: cMajor, climb: 0))
        _ = render(p, seconds: 1)
        p.droneEvent(.droneChord(track: 0, chord: DroneChord(), climb: 0))
        let o = render(p, seconds: 8)
        XCTAssertLessThan(peak(o.l[(o.l.count - 4800)...]), 1e-6, "released drone ends in silence")
    }

    func testInactiveTrackIgnoresItsChord() {
        let p = makePool()
        p.setDrone([DroneConfig](repeating: DroneConfig(), count: phTrackCount))   // no DRONE track
        p.droneEvent(.droneChord(track: 4, chord: cMajor, climb: 0))
        XCTAssertLessThan(peak(render(p, seconds: 1).l), 1e-7)
    }

    func testKeysNotesHoldUntilTheirGateCloses() {
        let p = makePool()
        p.setDrone(config(track: 3, keys: true))
        p.droneEvent(.droneOn(track: 3, midi: 57, gateId: 77))
        p.droneEvent(.droneOn(track: 3, midi: 64, gateId: 77))
        let held = render(p, seconds: 1.5)
        XCTAssertGreaterThan(peak(held.l[48000...]), 0.01, "KEYS notes sound")
        p.noteOff(77)
        let o = render(p, seconds: 8)
        XCTAssertLessThan(peak(o.l[(o.l.count - 4800)...]), 1e-6, "closing the gate releases the drone")
    }

    func testKeysTrackIgnoresFollowChords() {
        let p = makePool()
        p.setDrone(config(track: 3, keys: true))
        p.droneEvent(.droneChord(track: 3, chord: cMajor, climb: 0))
        XCTAssertLessThan(peak(render(p, seconds: 1).l), 1e-7, "KEYS plays only the track's notes")
    }

    func testScheduledChordLandsOnItsSample() {
        let p = makePool()
        p.setDrone(config(track: 1) { $0.attack = 0 })
        p.droneEvent(.droneChord(track: 1, chord: cMajor, climb: 0), at: 24_000)
        let o = render(p, seconds: 1)
        XCTAssertLessThan(peak(o.l[..<23_900]), 1e-7, "nothing before the scheduled sample")
        XCTAssertGreaterThan(peak(o.l[24_000...]), 0.001, "sound after it")
    }

    func testClimbAndKnobCornersStayBounded() {
        for corner in 0..<16 {
            let p = makePool()
            p.setDrone(config(track: 5) { s in
                let hi: Float = 1, lo: Float = 0
                s.detune = corner & 1 != 0 ? hi : lo; s.strings = corner & 2 != 0 ? hi : lo
                s.buzz = corner & 4 != 0 ? hi : lo; s.reso = corner & 8 != 0 ? hi : lo
                s.drive = hi; s.air = hi; s.rise = hi; s.level = hi; s.spread = hi; s.cut = corner & 1 != 0 ? lo : hi
                s.bandpass = corner & 2 != 0
            })
            p.droneEvent(.droneChord(track: 5, chord: DroneChord(midi: [36, 43, 52, 59, 62, 66], root: 0), climb: 1))
            let o = render(p, seconds: 1.5)
            XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite }, "corner \(corner) finite")
            XCTAssertLessThanOrEqual(peak(o.l), 2.5, "corner \(corner) bounded")
        }
    }

    // LEAD: in FOLLOW the track's own notes play a two-oscillator lead on top of the held chord (C side pinned by drone_lab).
    func testLeadSoundsInFollowAndReleasesWithItsGate() {
        let p = makePool()
        p.setDrone(config(track: 6))
        p.droneEvent(.droneChord(track: 6, chord: cMajor, climb: 0))
        let chordOnly = render(p, seconds: 1.5)
        p.droneEvent(.droneLead(track: 6, midi: 72, vel: 0.9, gateId: 55))
        let both = render(p, seconds: 0.5)
        XCTAssertGreaterThan(rms(both.l[12_000...]), rms(chordOnly.l[48_000...]) * 1.1, "the lead adds to the drone")
        p.droneEvent(.droneChord(track: 6, chord: DroneChord(), climb: 0))
        let leadOnly = render(p, seconds: 8)
        XCTAssertGreaterThan(peak(leadOnly.l[(leadOnly.l.count - 4800)...]), 0.005, "a held lead outlives the chord")
        p.noteOff(55)
        // The lead rings the sympathetic strings too (T60 about 3 s at the default STRINGS), so wait for them as well.
        let o = render(p, seconds: 8)
        XCTAssertLessThan(peak(o.l[(o.l.count - 4800)...]), 1e-6, "closing its gate silences the lead")
        XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite })
    }

    func testKeysTrackHasNoLead() {
        let p = makePool()
        p.setDrone(config(track: 3, keys: true))
        p.droneEvent(.droneLead(track: 3, midi: 69, vel: 1, gateId: 9))
        XCTAssertLessThan(peak(render(p, seconds: 1).l), 1e-7, "in KEYS the notes are the chord, the lead stays silent")
    }

    func testOneShotLeadEndsByItself() {
        let p = makePool()
        p.setDrone(config(track: 2))
        p.droneEvent(.droneLead(track: 2, midi: 64, vel: 1, gateId: 0))
        let o = render(p, seconds: 8)   // the note ends within half a second; the strings it rang take longer
        XCTAssertGreaterThan(peak(o.l[..<9_600]), 0.005, "a gateless note sounds")
        XCTAssertLessThan(peak(o.l[(o.l.count - 4800)...]), 1e-6, "and lets go by itself")
    }

    func testLeadZeroIsSilentAndSnarlStaysBounded() {
        let quiet = makePool()
        quiet.setDrone(config(track: 1) { $0.lead = 0 })
        quiet.droneEvent(.droneLead(track: 1, midi: 60, vel: 1, gateId: 3))
        XCTAssertLessThan(peak(render(quiet, seconds: 1).l), 1e-7, "LEAD 0 = no lead")
        for corner in 0..<8 {
            let p = makePool()
            p.setDrone(config(track: 1) { s in
                s.lead = 1; s.snarl = corner & 1 != 0 ? 1 : 0; s.leadWave = corner & 2 != 0 ? 1 : 0
                s.leadGlide = corner & 4 != 0 ? 1 : 0; s.drive = 1; s.reso = 1
            })
            p.droneEvent(.droneChord(track: 1, chord: cMajor, climb: 0))
            for (i, m) in [24.0, 108, 60, 30].enumerated() {
                p.droneEvent(.droneLead(track: 1, midi: Float(m), vel: 1, gateId: 3), at: Int64(i * 12_000))
            }
            let o = render(p, seconds: 1.5)
            XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite }, "corner \(corner) finite")
            XCTAssertLessThanOrEqual(peak(o.l), 2.5, "corner \(corner) bounded")
        }
    }
}
