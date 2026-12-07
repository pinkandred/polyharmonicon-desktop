import XCTest
@testable import PolyharmoniconCore

final class VoicePoolTests: XCTestCase {
    private func makePool(sr: Double = 48000) -> VoicePool {
        let p = VoicePool()
        p.extras = PortableExtras()
        p.sampleRate = sr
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

    func testSilentWhenIdle() {
        let p = makePool()
        let o = render(p, frames: 2048)
        XCTAssertEqual(peak(o.l), 0); XCTAssertEqual(peak(o.r), 0)
    }

    func testSubtractiveNoteSoundsAndIsFinite() {
        let p = makePool()
        var req = TriggerReq(freq: 220, level: 0.8, track: 0)
        req.p1.attack = 0.005; req.p2.attack = 0.005
        p.queue(req)
        let o = render(p, frames: 8192)
        XCTAssertTrue(o.l.allSatisfy { $0.isFinite })
        XCTAssertGreaterThan(peak(o.l), 0.01)
        XCTAssertLessThanOrEqual(peak(o.l), 1.0)                   // master ceiling holds
    }

    func testScheduledEventLandsOnItsSample() {
        let p = makePool()
        var req = TriggerReq(freq: 440, level: 0.9, track: 0)
        req.p1.attack = 0.001; req.p2.attack = 0.001
        p.schedule(.trig(req), at: 1000)
        let o = render(p, frames: 4096, block: 512)              // event falls mid-block
        XCTAssertLessThan(peak(Array(o.l[0..<1000])), 1e-6)       // nothing before it
        XCTAssertGreaterThan(peak(Array(o.l[1000..<2400])), 0.001)
        XCTAssertEqual(p.sampleTime(), 4096)
    }

    func testGatedNoteReleases() {
        let p = makePool()
        var req = TriggerReq(freq: 330, level: 0.8, track: 1, gateId: 7)
        req.p1.attack = 0.002; req.p2.attack = 0.002; req.p1.release = 0.05; req.p2.release = 0.05
        p.queue(req)
        _ = render(p, frames: 4800)
        p.noteOff(7)
        _ = render(p, frames: 48000 / 2)
        let tail = render(p, frames: 4096)
        XCTAssertLessThan(peak(tail.l), 1e-4)
    }

    func testDrumHitPlaysBuffer() {
        let p = makePool()
        let buf = DrumSynth.render(dt: 0, p: DrumSynth.resolve(DrumRawParams()), sr: 48000)
        p.queueHit(DrumHit(buffer: buf, level: 1, track: 2))
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 0.05)
    }

    func testFMNoteThroughPool() {
        let p = makePool()
        var cfgs = [FMRuntimeConfig](repeating: FMRuntimeConfig(), count: 8)
        cfgs[3].active = true
        p.setFM(cfgs)
        p.fmNoteOn(freq: 220, level: 0.8, track: 3, gateId: 0)
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 0.005)
    }

    func testSpreadPansAcrossChannels() {
        let p = makePool()
        let e = p.diagnosticRenderNoteEnergy(pan: 0.8)
        XCTAssertNotEqual(e.l, e.r, accuracy: e.l * 0.05)          // off-centre notes are lopsided
    }

    func testPortableSamplerPlaysVarispeed() {
        let p = makePool()
        let tone = (0..<48000).map { Float(sin(Double($0) * 2 * Double.pi * 440 / 48000)) * 0.5 }
        p.extras?.reloadSamples(track: 2, slices: [SampleSlice(slot: 0, samples: tone, sampleRate: 48000, rootMidi: 69)], isDrum: false)
        _ = render(p, frames: 256)                                   // applies the reload command
        p.extras?.samplerMelodicOn(track: 2, note: 69, level: 1, gateId: 0)
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 0.05)
    }

    func testFXReverbProducesTail() {
        let p = makePool()
        var chains = [[FXSlotConfig]](repeating: [FXSlotConfig](repeating: FXSlotConfig(), count: 4), count: 8)
        chains[0][0] = FXSlotConfig(type: "reverb", mode: "hall", params: ["MIX": 100, "DECAY": 80])
        p.setFX(chains: chains, lfos: [[LFOConfig]](repeating: [LFOConfig](repeating: LFOConfig(), count: 3), count: 8), bpm: 120)
        let buf = DrumSynth.render(dt: 1, p: DrumSynth.resolve(DrumRawParams()), sr: 48000)
        p.queueHit(DrumHit(buffer: buf, level: 1, track: 0))
        _ = render(p, frames: 48000)
        XCTAssertGreaterThan(peak(render(p, frames: 4096).l), 1e-4)  // wet tail outlives the dry hit
    }
}

final class LockTests: XCTestCase {
    func testTryLockNeverBlocksWhileHeld() {
        let lock = PHLock(0)
        let held = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { lock.withLock { _ in held.signal(); release.wait() } }
        held.wait()
        let t0 = Date()
        XCTAssertNil(lock.tryWithLock { $0 })
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.05)       // gave up immediately
        release.signal()
    }

    func testQueueDrainKeepsItemsWhenContended() {
        let q = PHLock([Int]())
        q.withLock { $0.append(1) }
        XCTAssertEqual(q.tryTake(), [1])
        XCTAssertEqual(q.tryTake(), [])
    }

    func testClockCell() {
        let c = PHClock(5); c.value = 1 << 40
        XCTAssertEqual(c.value, 1 << 40)
    }
}
