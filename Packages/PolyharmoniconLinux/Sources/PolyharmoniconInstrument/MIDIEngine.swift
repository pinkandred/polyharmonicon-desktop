import Foundation
import CPolyMIDI

/// ALSA sequencer MIDI: same surface as the CoreMIDI engine on the iPad. Appears in `aconnect -l`
/// as "Polyharmonicon" (In / Out); every readable port is auto-subscribed like iOS's
/// connect-to-everything input, and every writable port is a MIDI OUT destination.
final class MIDIEngine {
    static let shared = MIDIEngine()
    enum Transport { case start, stop, cont }

    var onNoteOn: ((Int, Double) -> Void)?      // (note, velocity 0…1)
    var onNoteOff: ((Int) -> Void)?
    var onClockPulse: ((UInt64) -> Void)?       // one 24-ppqn clock pulse at its host time (monotonic ns)
    var onTransport: ((Transport) -> Void)?
    var onSetupChanged: (() -> Void)?           // a device came or went (main thread)
    private var started = false
    var sourceCount: Int { Int(pm_source_count()) }

    func start() {
        guard !started else { return }
        started = true
        _ = pm_start { kind, a, b, t in
            let e = MIDIEngine.shared
            switch Int(kind) {
            case Int(PM_NOTE_ON): DispatchQueue.main.async { e.onNoteOn?(Int(a), Double(b) / 127.0) }
            case Int(PM_NOTE_OFF): DispatchQueue.main.async { e.onNoteOff?(Int(a)) }
            case Int(PM_CLOCK): DispatchQueue.main.async { e.onClockPulse?(t) }
            case Int(PM_START): DispatchQueue.main.async { e.onTransport?(.start) }
            case Int(PM_STOP): DispatchQueue.main.async { e.onTransport?(.stop) }
            case Int(PM_CONTINUE): DispatchQueue.main.async { e.onTransport?(.cont) }
            case Int(PM_SETUP): DispatchQueue.main.async { e.onSetupChanged?() }
            default: break
            }
        }
    }

    var destinationCount: Int { Int(pm_dest_count()) }
    func destinationName(_ i: Int) -> String {
        guard i >= 0, i < destinationCount else { return "—" }
        return String(cString: pm_dest_name(Int32(i))).uppercased()
    }

    func noteOn(note: Int, velocity: Int, channel: Int, dest: Int, hostTime: UInt64 = 0) {
        pm_send(Int32(0x90 | (channel & 0x0F)), Int32(note), Int32(max(1, velocity)), Int32(dest), hostTime)
    }
    func noteOff(note: Int, channel: Int, dest: Int, hostTime: UInt64 = 0) {
        pm_send(Int32(0x80 | (channel & 0x0F)), Int32(note), 0, Int32(dest), hostTime)
    }
    func programChange(_ program: Int, channel: Int, dest: Int) {
        pm_send(Int32(0xC0 | (channel & 0x0F)), Int32(program), 0, Int32(dest), 0)
    }
    /// CC 120 (all sound off) + CC 123 (all notes off) — the external panic pair.
    func allNotesOff(channel: Int, dest: Int) {
        pm_send(Int32(0xB0 | (channel & 0x0F)), 120, 0, Int32(dest), 0)
        pm_send(Int32(0xB0 | (channel & 0x0F)), 123, 0, Int32(dest), 0)
    }
    func clockPulse(hostTime: UInt64) { pm_send_realtime(0xF8, hostTime) }
    func transportStart(hostTime: UInt64 = 0) { pm_send_realtime(0xFA, hostTime) }
    func transportStop() { pm_send_realtime(0xFC, 0) }
}
