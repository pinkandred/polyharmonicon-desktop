import XCTest
@testable import PolyharmoniconCore

/// The engine has sixteen tracks: every voice type, the per-track mixer (gain / pan), the per-track FX and the meters work on tracks 9–16
/// exactly as on tracks 1–8, and a caller that only knows eight tracks (an old project, an older test) can never make the render thread
/// index past the end.
final class SixteenTrackEngineTests: XCTestCase {
    private func makePool() -> VoicePool {
        let p = VoicePool()
        p.extras = PortableExtras()
        p.sampleRate = 48000
        return p
    }
    private func render(_ p: VoicePool, frames: Int, block: Int = 256) -> (l: [Float], r: [Float]) {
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
    private func peak(_ a: [Float]) -> Float { a.map { abs($0) }.max() ?? 0 }
    private func meter(_ p: VoicePool, _ t: Int) -> Float { p.meterTracks[t] }
    private func note(_ p: VoicePool, track t: Int, freq: Double = 220) {
        var req = TriggerReq(freq: freq, level: 0.8, track: t)
        req.p1.attack = 0.003; req.p2.attack = 0.003
        p.queue(req)
    }

    func testTheEngineHasSixteenTracks() {
        XCTAssertEqual(phTrackCount, 16)
        XCTAssertEqual(phTracksPerPage, 8)
        XCTAssertEqual(ResampleTap.masterSource, 16, "the master tap sits after the sixteen tracks")
    }

    func testEveryTrackOfBothPagesSoundsAndMetersItself() {
        for t in 0..<phTrackCount {
            let p = makePool()
            note(p, track: t)
            let o = render(p, frames: 8192)
            XCTAssertGreaterThan(peak(o.l), 0.01, "track \(t + 1) is audible")
            XCTAssertGreaterThan(meter(p, t), 0.005, "track \(t + 1) meters")
            for other in 0..<phTrackCount where other != t { XCTAssertLessThan(meter(p, other), 1e-6, "only track \(t + 1) meters") }
        }
    }

    func testPerTrackGainIsIndependentOnBothPages() {
        let p = makePool()
        note(p, track: 3); note(p, track: 12, freq: 330)
        var g = [Float](repeating: 1, count: phTrackCount); g[12] = 0
        p.setGains(g)
        _ = render(p, frames: 8192)
        XCTAssertGreaterThan(meter(p, 3), 0.005)
        XCTAssertLessThan(meter(p, 12), 1e-6, "a muted (gain 0) track on page 2 is silent")
        // solo-style: everything but track 15 silenced
        let q = makePool()
        for t in [2, 9, 15] { note(q, track: t, freq: 200 + 40 * Double(t)) }
        var s = [Float](repeating: 0, count: phTrackCount); s[15] = 1
        q.setGains(s)
        _ = render(q, frames: 8192)
        XCTAssertGreaterThan(meter(q, 15), 0.005)
        XCTAssertLessThan(meter(q, 2), 1e-6); XCTAssertLessThan(meter(q, 9), 1e-6)
    }

    func testPanOnUpperTracks() {
        let p = makePool()
        var pan = [Float](repeating: 0.5, count: phTrackCount); pan[14] = 0
        p.setPan(pan)
        note(p, track: 14)
        let o = render(p, frames: 8192)
        XCTAssertGreaterThan(peak(o.l), 0.01)
        XCTAssertLessThan(peak(o.r), peak(o.l) * 0.1, "track 15 panned hard left stays left")
    }

    func testFMDrumAndSamplerVoicesOnUpperTracks() {
        let p = makePool()
        var cfgs = [FMRuntimeConfig](repeating: FMRuntimeConfig(), count: phTrackCount)
        cfgs[11].active = true
        p.setFM(cfgs)
        p.fmNoteOn(freq: 220, level: 0.8, track: 11, gateId: 0)
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 0.005)
        XCTAssertGreaterThan(meter(p, 11), 0.001, "FM on track 12")

        let d = makePool()
        let buf = DrumSynth.render(dt: 0, p: DrumSynth.resolve(DrumRawParams()), sr: 48000)
        d.queueHit(DrumHit(buffer: buf, level: 1, track: 9))
        XCTAssertGreaterThan(peak(render(d, frames: 4096).l), 0.05)
        XCTAssertGreaterThan(meter(d, 9), 0.01, "a drum hit on track 10")

        let s = makePool()
        let tone = (0..<48000).map { Float(sin(Double($0) * 2 * Double.pi * 440 / 48000)) * 0.5 }
        s.extras?.reloadSamples(track: 13, slices: [SampleSlice(slot: 0, samples: tone, sampleRate: 48000, rootMidi: 69)], isDrum: false)
        _ = render(s, frames: 256)
        s.extras?.samplerMelodicOn(track: 13, note: 69, level: 1, gateId: 0)
        XCTAssertGreaterThan(peak(render(s, frames: 4096).l), 0.05)
        XCTAssertGreaterThan(meter(s, 13), 0.01, "a sample on track 14")
        XCTAssertEqual(s.extras?.samplerTriggerCount(track: 13), 1, "the routing counter covers track 14")
    }

    func testFXChainOnTheLastTrack() {
        let p = makePool()
        var chains = [[FXSlotConfig]](repeating: [FXSlotConfig](repeating: FXSlotConfig(), count: 4), count: phTrackCount)
        chains[15][0] = FXSlotConfig(type: "reverb", mode: "hall", params: ["MIX": 100, "DECAY": 80])
        p.setFX(chains: chains, lfos: [[LFOConfig]](repeating: [LFOConfig](repeating: LFOConfig(), count: 3), count: phTrackCount), bpm: 120)
        let buf = DrumSynth.render(dt: 1, p: DrumSynth.resolve(DrumRawParams()), sr: 48000)
        p.queueHit(DrumHit(buffer: buf, level: 1, track: 15))
        _ = render(p, frames: 48000)
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 1e-4, "track 16's reverb tail outlives the dry hit")
        // the same hit on track 8 (no FX there) is gone by then
        let q = makePool()
        q.setFX(chains: chains, lfos: [[LFOConfig]](repeating: [LFOConfig](repeating: LFOConfig(), count: 3), count: phTrackCount), bpm: 120)
        q.queueHit(DrumHit(buffer: buf, level: 1, track: 7))
        _ = render(q, frames: 48000)
        XCTAssertLessThan(peak(render(q, frames: 4096).l), 1e-4)
    }

    func testCallersWithEightTracksNeverReachPastTheEnd() {
        // the older API shape: eight-entry arrays. The pool pads them to sixteen tracks of defaults instead of crashing the render thread.
        let p = makePool()
        p.setGains([Float](repeating: 1, count: 8)); p.setPan([Float](repeating: 0.5, count: 8)); p.setMorph([Float](repeating: 0.5, count: 8))
        p.setFM([FMRuntimeConfig](repeating: FMRuntimeConfig(), count: 8))
        p.setGranular([GranularConfig](repeating: GranularConfig(), count: 8))
        p.setFX(chains: [[FXSlotConfig]](repeating: [FXSlotConfig](repeating: FXSlotConfig(), count: 4), count: 8),
                lfos: [[LFOConfig]](repeating: [LFOConfig](repeating: LFOConfig(), count: 3), count: 8), bpm: 120)
        note(p, track: 15)
        let o = render(p, frames: 4096)
        XCTAssertTrue(o.l.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(peak(o.l), 0.01, "track 16 still sounds (default gain, centred)")
    }

    func testStressAllSixteenTracksAtOnceStaysFiniteAndInsideTheCeiling() {
        let p = makePool()
        for t in 0..<phTrackCount { note(p, track: t, freq: 110 * pow(2, Double(t) / 12)) }
        let o = render(p, frames: 24000)
        XCTAssertTrue(o.l.allSatisfy { $0.isFinite } && o.r.allSatisfy { $0.isFinite })
        XCTAssertLessThanOrEqual(peak(o.l), 1.0); XCTAssertLessThanOrEqual(peak(o.r), 1.0)
        for t in 0..<phTrackCount { XCTAssertGreaterThan(meter(p, t), 0.0005, "track \(t + 1)") }
    }
}
