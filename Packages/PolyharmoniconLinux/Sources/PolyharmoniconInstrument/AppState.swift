
#if canImport(SwiftUI) && !POLYHARMONICON_DESKTOP
import SwiftUI
#endif
#if canImport(UIKit)
import UIKit
#endif
import Foundation
import PolyharmoniconCore
#if canImport(QuartzCore) && !POLYHARMONICON_DESKTOP
import QuartzCore
#endif
#if canImport(CoreMIDI) && !POLYHARMONICON_DESKTOP
import CoreMIDI
#endif

/// Strike velocity: where the finger lands on a pad sets how hard it plays — top edge ≈ +25 %,
/// centre = the pad's normal level (unchanged from before), bottom edge ≈ −60 %. InstantPress sets
/// it for exactly the duration of the synchronous press handler (like a gate id), so every note that
/// press triggers — a whole chord included — shares it; sequencer, MIDI in and strip notes never see it.
enum StrikeContext {
    static var scale: Double = 1                       // main thread only
    static func scale(forY y: CGFloat, height h: CGFloat) -> Double {
        guard h > 1 else { return 1 }
        let f = Double(min(1, max(0, y / h)))            // 0 = top, 1 = bottom
        return f < 0.5 ? 1.25 - 0.5 * f : 1.0 - (f - 0.5) * 1.2
    }
}

/// Where projects and exports live: the app's Documents folder on iPadOS, the XDG data directory
/// (~/.local/share/polyharmonicon) on Linux.
func appDocumentsDirectory() -> URL {
#if os(Linux) || POLYHARMONICON_DESKTOP
    return polyharmoniconDataDirectory()
#else
    return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
#endif
}

extension SynthEngine {
    /// Panel OSC knobs → engine oscillator parameters (shared by every platform's engine).
    static func resolve(_ o: OscParams, detune: Double) -> SubOscParams {
        var s = SubOscParams()
        s.type = Int(floor(o.waveform / 26)) % 4
        let octave = Int(floor(o.octave / 20)) - 2
        s.octMult = pow(2.0, Double(octave))
        s.detune = detune
        s.cutoff = o.filter / 100
        s.resonance = o.resonance / 100
        s.attack = 0.005 + (o.attack / 100) * 0.5
        s.decay = 0.05 + (o.decay / 100) * 1.5
        s.sustain = o.sustain / 100
        s.release = 0.05 + (o.release / 100) * 2
        return s
    }
}

/// v2: SEQ/PLAY are gone. The pad well is permanently split (sequencer + performance);
/// `.none` means no editing mode is active and the eight knobs default to sequencer params.
/// The five editing modes touch only the knob grid + display, never the pad well.
enum Mode: String, CaseIterable {
    // v9: each case is a DISPLAY GROUP, not a grid reconfigurer. `.none` is the SEQ home group
    // (its raw value is "SEQ"); the grids stay permanent regardless of which group is selected.
    case none = "SEQ", ENGINE, SOUND, FX, MIX, SCALE, PTRN
}

/// v9 mode-bar buttons = display-group selectors (SHIFT is a separate held key). SEQ (.none) is the
/// home group; ENGINE replaces the retired hold-track+octave type/engine gesture.
let editModes: [Mode] = [.none, .ENGINE, .SOUND, .FX, .MIX, .SCALE, .PTRN]

/// v9 SEQ hold-to-edit: identifies the held melodic step whose p-locks the encoders edit.
struct StepRef: Equatable { var row: Int; var si: Int }

struct OscParams: Codable {
    var waveform: Double
    var octave: Double
    var filter: Double
    var resonance: Double
    var attack: Double
    var decay: Double
    var sustain: Double
    var release: Double
}

struct TrackSynth: Codable {
    // New tracks start on the ANALOG SUB voice (AppState.subVoice). CUT 84 / 80 are the classic defaults' filter
    // frequencies (6.7 kHz / 5.2 kHz, at C3) on the analog voice's exponential knob; saved tracks keep their own.
    var osc1 = OscParams(waveform: 0,  octave: 50, filter: 84, resonance: 20,
                         attack: 8, decay: 55, sustain: 45, release: 40)
    var osc2 = OscParams(waveform: 30, octave: 50, filter: 80, resonance: 25,
                         attack: 8, decay: 55, sustain: 45, release: 40)
}

/// M2DX-Core / LostFrequencyModulator — Digitone-style operator params (0…100 knob space).
struct FMTrackParams: Codable {
    // OPS page: ratio index, FM depth, feedback, operator levels, detune, haunt
    var ratio = FMRatioTable.knobIndex(for: 1.0)   // default 1:1
    var depth = 32.0
    var feedback = 0.0
    var carrierLevel = 78.0
    var modLevel = 52.0
    var detune = 50.0          // 50 = center (0 cents), 0 = −50¢, 100 = +50¢
    var haunt = 0.0
    // MOD page — modulator envelope (Digitone-style timbre sweep)
    var modAttack = 3.0
    var modDecay = 38.0
    var modSustain = 0.0
    var modRelease = 28.0
    // ADSR page — amplitude envelope. EP-voiced init: instant attack, singing ~1.2 s decay,
    // low sustain — a pure sine through this envelope IS the digital electric piano.
    var attack = 0.0
    var decay = 58.0
    var sustain = 22.0
    var release = 16.0
    /// 4×4 cross-mod matrix [source][dest], 0…100 knob space.
    var matrix: [[Double]] = Array(repeating: Array(repeating: 0, count: 4), count: 4)
    // FILT page — per-voice lowpass. Optionals so older project snapshots decode cleanly;
    // nil = the open/neutral defaults below (filter audibly bypassed).
    var filterCutoff: Double? = nil    // default 100 = wide open
    var filterRes: Double? = nil       // default 0
    var filterEnvAmt: Double? = nil    // default 0
    // mk2 macro surface (optionals so older snapshots decode; nil = the warm defaults below).
    // TONE drives both modulator stacks through a perceptual curve — the one knob that takes
    // a patch from pure sine to full clang. depth/modLevel became legacy/trim underneath it.
    var fmTone: Double? = nil
    var algo: Double? = nil            // knob → the engine's 8 algorithms
    var color: Double? = nil           // HARM waveshaping, 50 = neutral
    var outMix: Double? = nil          // X→Y output tap crossfade
    // Legacy fields (decoded for project migration; not shown in UI)
    var index: Double? = nil
    var tone: Double? = nil
    var level: Double? = nil

    // Voice-quality extensions (FILT page rows 4-7). Optionals: nil = the exact pre-upgrade
    // sound (mono, no key follow, no offset, classic feedback), so old saves are untouched.
    var width: Double? = nil           // per-voice stereo spread, 0 = mono (legacy)
    var ktrack: Double? = nil          // key tracking of brightness: highs soften, lows bloom
    var offset: Double? = nil          // fixed-Hz B-op offset, 50 = none (EP/bell beating)
    var growl: Double? = nil           // extended, saturated feedback range beyond FDBK
    // PRISM voice (FMPrism.swift). `voice` 100 = PRISM (a fresh track), nil / 0 = CLASSIC (every saved project and preset
    // made before PRISM decodes to nil, so it keeps sounding exactly as it did). STRIKE / TOUCH only exist on PRISM.
    var voice: Double? = 100
    var strike: Double? = nil          // fast index burst at the attack (mallet / tine "hit"); nil = 40
    var touch: Double? = nil           // how much velocity opens the spectrum; nil = 60

    var fmToneEff: Double { fmTone ?? 0 }               // default: a TRUE sine — zero modulation at init;
                                                        // the first TONE turn is where FM begins
    var algoEff: Double { algo ?? 100.0 / 7.0 }         // default: PAIRS (gentle 2-op)
    var colorEff: Double { color ?? 50 }
    var outMixEff: Double { outMix ?? 0 }
    var widthEff: Double { width ?? 0 }
    var ktrackEff: Double { ktrack ?? 0 }
    var offsetEff: Double { offset ?? 50 }
    var growlEff: Double { growl ?? 0 }
    var voiceEff: Double { voice ?? 0 }
    var prism: Bool { voiceEff >= 50 }
    var strikeEff: Double { strike ?? 40 }
    var touchEff: Double { touch ?? 60 }

    /// Fill the mk2 macro fields on data that predates them. The legacy depth knob drove
    /// levA directly on the CHAIN algorithm — map it back through the tone curve and pin
    /// the algorithm so old patches keep their character instead of resetting to warm sine.
    mutating func fillMK2Defaults() {
        guard fmTone == nil else { return }
        fmTone = min(100, pow(max(0, depth) / 100, 1.0 / 1.6) * 100)
        algo = 0
        color = 50
        outMix = 0
    }
}

enum WorkspaceMode: String, Codable {
    case seq = "SEQ"
    case split = "SPLIT"
    case play = "PLAY"
}

final class AppState: ObservableObject {
    /// Sequencer rows per track. Melodic tracks use rows 0…7 (scale degrees); a drum track uses one row per voice (0…15).
    static let laneRows = 16
    /// `chordSources` key of a chord played live on the pads (0…15 are the sequenced chord tracks).
    static let livePadSource = phTrackCount
    /// The instrument has sixteen tracks; the panel shows eight at a time (`trackPage`: 0 = tracks 1–8, 1 = tracks 9–16).
    static let trackCount = phTrackCount
    static let tracksPerPage = phTracksPerPage
    /// Which bank of eight tracks the track selectors, the mixer strip and the pattern overview currently show.
    /// Pure view state: nothing musical depends on it, it is never saved, and selecting a track on the other bank flips it.
    @Published var trackPage: Int = 0
    /// The track a visible selector (0…7) addresses on the current page.
    func trackForSelector(_ i: Int) -> Int { max(0, min(AppState.trackCount - 1, trackPage * AppState.tracksPerPage + i)) }
    func setTrackPage(_ p: Int) {
        let pages = AppState.trackCount / AppState.tracksPerPage
        let np = ((p % pages) + pages) % pages
        guard np != trackPage else { return }
        trackPage = np
    }
    func toggleTrackPage() { setTrackPage(trackPage + 1) }
    /// Time of the last desktop-roll edit (coalesces undo snapshots).
    var lastDeskEdit = Date.distantPast
    @Published var workspaceMode: WorkspaceMode = .split
    @Published var mode: Mode = .none {         // .none = no editing mode (knobs = sequencer params)
        didSet {
            if mode != .FX { fxPickerOpen = false }          // FX picker is only meaningful in FX mode
            if mode != .SOUND { exitSampleAssign() }         // sample-assign flow lives in SOUND only
            if mode != oldValue {                            // land on the group's first page
                page = 0
                if mode == .FX { selectedFxSlot = 0 }
            }
        }
    }
    @Published var page: Int = 0                 // knob sub-page within the active mode (page encoder)
    @Published var shift: Bool = false          // SHIFT held key (octave pads, lane arm, chord commit, type cycle)
    // ---- pick-and-place (v2 unified well) ----
    @Published var lastPlayed: [Int] = Array(repeating: 0, count: AppState.trackCount)     // last pitch row / drum lane played per track
    @Published var lastPlayedOct: [Int] = Array(repeating: 0, count: AppState.trackCount)  // octave offset of that last note
    @Published var seqCursor: [Int] = Array(repeating: 0, count: AppState.trackCount)      // next top-grid placement step per track
    @Published var track: Int = 0 { didSet { if track != oldValue { trackPage = track / AppState.tracksPerPage; armedDrumLane = nil; heldStep = nil; latchedStep = nil; exitSampleAssign(); endStripGestures(on: oldValue); SynthEngine.shared.setSelectedTrack(track) } } }
    // ---- system menu ----
    @Published var menuOpen: Bool = false
    @Published var menuCursor: Int = 0
    @Published var sampleBrowserSubmenu: String? = nil
    @Published var documentFiles: [URL] = []
    // ---- FX slot picker (utility bar drives the selected slot's effect list in FX mode) ----
    @Published var fxPickerOpen: Bool = false
    @Published var fxPickerCursor: Int = 0
    @Published var metronome: Bool = false
    @Published var countIn: Bool = true
    // A global key/scale change never rewrites the harmony that is sounding: chords are explicit and absolute.
    @Published var root: Int = 0 {
        didSet { pushFXMusic() }
    }
    @Published var scale: String = "Minor" {
        didSet { pushFXMusic() }
    }
    @Published var bpm: Int = 128 {
        didSet { if bpm != oldValue { pushDrone() } }      // DRONE beats are tempo-locked
    }
    @Published var padOctave: [Int] = Array(repeating: 0, count: AppState.trackCount)
    // Which track button is currently being held (A5: hold track + octave button cycles its type).
    @Published var heldTrack: Int? = nil
    var heldTrackDidCycle = false      // set when a held track was type-cycled, so release isn't read as a tap
    /// Tracks 9–16 start as empty melodic tracks (the usual home of derived voices).
    static let defaultTrackTypes: [String] = ["melodic", "melodic", "melodic", "chord", "drum", "drum", "drum", "drum"]
        + Array(repeating: "melodic", count: AppState.trackCount - 8)
    @Published var trackTypes: [String] = AppState.defaultTrackTypes {
        didSet { droneRoutingChanged() }                    // a DRONE track retyped to drum/texture stops droning
    }
    @Published var tracks: [TrackSynth] = (0..<AppState.trackCount).map { _ in TrackSynth() }
    @Published var strumMode: [Bool] = Array(repeating: false, count: AppState.trackCount)   // legacy (kept for old saves)
    // Touch-strip mode per track (ENGINE ▸ STRIP encoder). Meaning depends on track type:
    //   melodic: 0 MOD · 1 GLIDE · 2 SNAP · 3 MORPH (wavetable engine only)
    //   drum: 0 MOD · 1 ROLL      chord: 0 STRUM · 1 HOLD      texture: SCRUB (fixed)
    @Published var stripMode: [Int] = Array(repeating: 0, count: AppState.trackCount)
    var stripModValue: [Double] = Array(repeating: 0, count: AppState.trackCount)   // live MOD position; reverts to 0
    private var stripHarpGates: [Int] = []                        // HOLD-mode plucks awaiting release
    private var rollTimer: DispatchSourceTimer?
    private var rollDivIdx = -1

    // drums: [track][pad] raw 0..100 params
    @Published var drumParams: [[DrumRawParams]] =
        (0..<AppState.trackCount).map { _ in (0..<16).map { _ in DrumRawParams() } }
    @Published var drumSeqBank: [Int] = Array(repeating: 0, count: AppState.trackCount)
    @Published var activeFill: Int? = nil
    @Published var activeFillTrack: Int = 0
    @Published var activePerfFx: Int? = nil
    @Published var activePerfFxTrack: Int = 0
    // SHIFT+tap latches a fill/perf pad on until tapped again (not @Published: visuals key off active*)
    var fillLatched = false
    var perfFxLatched = false
    private var fillHoldStart = Date.distantPast    // drives hold-time escalation of BUILD/ROLL/SCRAMBLE
    private var fillHalfToggle = false              // HALF-TIME: advance the walk every other tick
    private var perfFxStart = Date.distantPast      // drives the sweep/decay animation of held perf FX
    private var perfFxHitCount = 0                  // SPIRAL DN/UP: each successive hit pitches further

    // chords / harp
    @Published var lastChordFreqs: [Double] = []
    @Published var activeMod: String? = nil
    @Published var lastPlayedChords: [Int: ChordMemory] = [:]   // keyed by foundation row

    // ---- Chord Mode v2 (Phase 4): discovery climb + progression holder ----
    // Scale rows 0–5. Row 0 is derived from the global key (never stored); 1–5 lock as you climb.
    @Published var lockedScaleRows: [LockedScale?] = Array(repeating: nil, count: 6)
    @Published var suggestionRow: [SuggestedChord] = []        // current suggestion set
    @Published var suggestionZone: Int = -1                    // scale-row index showing suggestions (1…5), -1 = none
    /// The chord grid IS the chord track's progression. (It used to be one shared 64-step
    /// scratchpad the grid displayed while each chord track played its own copy — with two chord
    /// tracks, what you saw wasn't what played.) Reads/writes go to the selected chord track, or the
    /// first chord track when another type is selected.
    var progressionHolder: [ChordRef?] {
        get {
            guard let h = holderTrack, let p = chordTrackProgression[h] else { return AppState.emptyProgression }
            return p.count >= 64 ? p : p + Array(repeating: nil, count: 64 - p.count)
        }
        set {
            guard let h = holderTrack else { return }
            chordTrackProgression[h] = newValue
        }
    }
    static let emptyProgression: [ChordRef?] = Array(repeating: nil, count: 64)
    private var holderTrack: Int? { trackTypes[track] == "chord" ? track : trackTypes.firstIndex(of: "chord") }
    @Published var selectedDiscoveryChord: ChordRef? = nil     // last-tapped chord, armed for holder placement
    @Published var chordAnchorRow: Int = 0 {                   // "you are here" highlight (scale row)
        didSet { if chordAnchorRow != oldValue { droneClimbPending = chordAnchorRow > oldValue ? 1 : -1 } }   // DRONE: up = rise, down = fall
    }
    @Published var chordAnchorDegree: Int = -1
    // Per-track pasted progression that drives chord-track playback (overwrite on export).
    @Published var chordTrackProgression: [[ChordRef?]?] = Array(repeating: nil, count: AppState.trackCount)
    // Chord playback character (sequencer path only; live pads keep the plain voicing):
    // VOICE picks the inversion nearest the previous chord, GATE holds notes until the next
    // chord fires, STRUM rolls the notes across up to ~120 ms.
    @Published var chordVoiceLead: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var chordSustain: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var chordStrum: [Int] = Array(repeating: 0, count: AppState.trackCount)
    /// Chord tracks: where the touch-strip harp (STRUM / HOLD) sounds. -1 = SELF (the chord
    /// track's own voice); otherwise a melodic track index — the held chord is plucked through
    /// that track's engine, octave, FX, mixer and arp, and recorded onto its sequence.
    @Published var strumDest: [Int] = Array(repeating: -1, count: AppState.trackCount)
    // PAD trigger mode (chord tracks): false = SOUND (tap a pad plays the chord, as before);
    // true = SELECT (tap only arms the chord for the touch strip — the strum/harp makes the sound).
    @Published var chordPadSilent: [Bool] = Array(repeating: false, count: AppState.trackCount)
    private var lastVoicedFreqs: [[Double]] = Array(repeating: [], count: AppState.trackCount)  // voice-leading continuity
    private var chordGateIds: [Int] = Array(repeating: 0, count: AppState.trackCount)           // open sustain gate per track
    private var chordVoiceToken: [Int] = Array(repeating: 0, count: AppState.trackCount)        // cancels stale strum notes

    // FX + modulation
    @Published var fxChains: [[FXSlotConfig]] =
        (0..<AppState.trackCount).map { _ in (0..<6).map { _ in FXSlotConfig() } }
    @Published var fxLFOs: [[LFOConfig]] = (0..<AppState.trackCount).map { _ in (0..<6).map { _ in LFOConfig() } }
    @Published var synthLFOs: [[LFOConfig]] = (0..<AppState.trackCount).map { _ in (0..<3).map { _ in LFOConfig() } }
    @Published var mappingLfo: (track: Int, idx: Int, bank: String)? = nil
    @Published var selectedFxSlot = 0
    @Published var fxBank = 0                      // 0 / 1: which six parameters of a delay-family slot the encoders address
    @Published var selectedDrumPad = 0

    // mixer
    static let defaultVol: [Double] = [71, 90, 71, 92, 88, 81, 92, 72] + Array(repeating: 80, count: AppState.trackCount - 8)
    @Published var vol: [Double] = AppState.defaultVol
    @Published var pan: [Double] = Array(repeating: 50, count: AppState.trackCount)   // 0=hard L, 50=center, 100=hard R
    @Published var soloed: [Bool] = Array(repeating: false, count: AppState.trackCount)
    // follow / harmonize (melodic tracks track the current chord)
    @Published var follow: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var followMode: [Int] = Array(repeating: 0, count: AppState.trackCount) // 0 = SNAP, 1 = TRANSPOSE
    @Published var activeChordRef: ChordRef? = nil           // the harmony FOLLOW reads: the most recently heard chord source
    /// Where FOLLOW's harmony comes from. Keys 0…15 = the last chord a sequenced chord track voiced; `livePadSource` (16) = a live pad.
    /// A source disappears when its track is muted, cleared, retyped or the transport stops (live pads stay).
    struct ChordSource { var ref: ChordRef?; var mask: UInt16; var stamp: Int; var freqs: [Double] = [] }
    var chordSources: [Int: ChordSource] = [:]
    private var chordStamp = 0
    /// The chords the player has walked through in the discovery climb (newest last). Session state, never saved.
    var chordHistory: [ChordRef] = []
    /// FOLLOW memory per melodic track: the previous source / output note (MIDI), reset with the transport.
    var followPrevSrc: [Int?] = Array(repeating: nil, count: AppState.trackCount)
    var followPrevOut: [Int?] = Array(repeating: nil, count: AppState.trackCount)
    var followStepIndex: Int = 0                             // set around a step trigger (strong/weak decision)
    // A4: per-track chromatic toggle for the melodic 4ths grid (default scale-locked).
    @Published var chromatic: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var drumShowSamples: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var drumFxTarget: [[Bool]] = (0..<AppState.trackCount).map { _ in Array(repeating: true, count: 8) }
    @Published var isTriggeringFill = false

    // ---- sampler (v3 Part B/C) ----
    @Published var sampleLibrary: [Sample] = []
    /// MULTI-SAMPLE: per melodic track, the key / velocity zones (empty = the classic single sample in slot 0, whole keyboard).
    @Published var selectedZone: [Int] = Array(repeating: 0, count: AppState.trackCount)
    /// Linux-only capture / AUTO SAMPLE workflow (nil on iPad: those pages are not offered there).
    var samplerWorkflow: SamplerWorkflowHooks?
    @Published var trackZones: [[SampleZone]] = (0..<AppState.trackCount).map { _ in [] }
    /// Per-track sampler options: velocity cross-fade width (0 = discrete layers) and the legacy (linear) read for A/B.
    @Published var samplerVelFade: [Int] = Array(repeating: 0, count: AppState.trackCount)
    @Published var samplerLegacy: [Bool] = Array(repeating: false, count: AppState.trackCount)
    // 16 sample slots per track. Drum = the 16 left-half pads (B4 left/right split);
    // melodic/chord = slot 0 is the pitched instrument.
    @Published var trackSampleIds: [[UUID?]] = (0..<AppState.trackCount).map { _ in Array(repeating: nil, count: 16) }
    @Published var selectedSamplePad: [Int] = Array(repeating: 0, count: AppState.trackCount)  // focused drum slot for SOUND editing
    @Published var importing = false                 // drives the .fileImporter sheet
    var importTarget: (track: Int, slot: Int) = (0, 0)
    func beginImport(track t: Int, slot: Int) { importTarget = (t, slot); importing = true }

    // ---- v9 Part 3: sample assignment flow (browser replaces direct file-load) ----
    @Published var sampleAssignMode = false          // drum: "PRESS PAD TO SELECT" armed (pads glow)
    @Published var sampleBrowserOpen = false          // library browser overlay visible
    @Published var sampleBrowserCursor: Int = 0       // cursor position for hardware-style UP/DOWN/ENTER scrolling
    var sampleAssignTarget: (track: Int, slot: Int)? = nil   // where a picked sample lands
    static let assignGlowHex = "#E0529C"             // raspberry — deliberately outside the 8 track accents
    @Published var currentChordPCs: [Int] = []
    // pattern bank
    @Published var patterns: [[[[Bool]]]?] = Array(repeating: nil, count: 16)
    @Published var patternOcts: [[[[Int]]]?] = Array(repeating: nil, count: 16)   // per-step octave per slot
    // Per-step detail per pattern slot (velocity / nudge / length / condition). The bank used to
    // hold only on/off + octave, so these leaked between patterns: a long note or a nudge set
    // on pattern 1 played on the same step of pattern 2. nil = never visited (defaults).
    var patternVels:   [[[[Double]]]?] = Array(repeating: nil, count: 16)
    var patternNudges: [[[[Int]]]?]    = Array(repeating: nil, count: 16)
    var patternGates:  [[[[Int]]]?]    = Array(repeating: nil, count: 16)
    var patternConds:  [[[[Int]]]?]    = Array(repeating: nil, count: 16)
    /// Chord progressions per pattern slot (every track's), so a verse and a chorus can differ.
    var patternChords: [[[ChordRef?]?]?] = Array(repeating: nil, count: 16)
    var patternSemis: [[[[Int]]]?] = Array(repeating: nil, count: 16)
    @Published var activePattern = 0

    // ======================================================
    //  v5 Phase 1 — Song Mode (pattern chain + queue capture)
    // ======================================================
    // Ordered list of pattern indices (0–15) the song plays through.
    @Published var songChain: [Int] = []
    @Published var isQueueRecording: Bool = false   // capture pattern taps into the chain (silent)
    @Published var currentChainIndex: Int = 0       // next chain slot to load at the loop boundary
    @Published var chainPlayingIndex: Int = -1      // chain slot currently sounding (display highlight)
    @Published var ptrnChainView: Bool = false      // PTRN editor view: false = PATTERNS, true = CHAIN
    @Published var chainCursor: Int = 0             // selected chain step for on-screen editing
    private var chainStepCounter = 0               // steps elapsed in the current pattern loop
    private var chainBarLen = 16                    // master length (steps) of the current pattern

    // ======================================================
    //  v5 Phase 2 — Bounce / export to stereo WAV
    // ======================================================
    @Published var isBouncing: Bool = false
    @Published var bounceProgress: Double = 0.0     // 0…1
    @Published var bounceDone: Bool = false         // render finished, file ready to share
    @Published var lastBounceFileURL: URL? = nil
    @Published var showShareSheet: Bool = false
    private var bouncePatternList: [Int] = []
    private var bounceIndex = 0
    private var bounceStepInPattern = 0
    private var bounceStepsTotal = 1
    private var bounceStepsDone = 0
    private var bounceTailing = false

    // ======================================================
    //  v5 Phase 3 — single-level undo (patterns only)
    // ======================================================
    /// One undo point: the whole pattern grid with every piece of step detail and the chord progressions.
    struct UndoSnap {
        var pattern = 0
        var seqs: [[[Bool]]]; var octs: [[[Int]]]; var vel: [[[Double]]]; var nudge: [[[Int]]]; var gate: [[[Int]]]
        var cond: [[[Int]]]; var chords: [[ChordRef?]?]; var semi: [[[Int]]]
        var lengths: [Int] = []                 // a derived voice may have changed a track's loop length
    }
    /// A short stack (16): MUTATE, GENERATE, TRANSFORM, KEEP … each take one, so "that wasn't it" can be said more than once.
    private var undoStack: [UndoSnap] = []
    @Published var undoAvailable = false
    var hasUndo: Bool { !undoStack.isEmpty }
    var mutateCount = 0, transformCount = 0
    var lastEuclidKey = -1
    var undoDepth: Int { undoStack.count }

    // ---- v4 wavetable engine ----
    // Per-track engine selector (Phase 5): 0 = subtractive, 1 = wavetable, 2 = sampler.
    @Published var trackEngine: [Int] = Array(repeating: 0, count: AppState.trackCount) {
        didSet { droneRoutingChanged() }                    // however the engine changes (switch, preset, load), DRONE follows
    }
    // ---- MIDI OUT engine (trackEngine == 5): the track sequences an external instrument ----
    @Published var midiOutChannel: [Int] = Array(repeating: 0, count: AppState.trackCount)    // 0…15 → CH 1…16
    @Published var midiOutDest: [Int] = Array(repeating: 0, count: AppState.trackCount)       // 0 = ALL destinations
    @Published var midiOutTranspose: [Int] = Array(repeating: 0, count: AppState.trackCount)  // −24…+24 semitones
    @Published var midiOutVel: [Int] = Array(repeating: 0, count: AppState.trackCount)        // 0 = as played, else fixed 1…127
    @Published var midiOutProgram: [Int] = Array(repeating: -1, count: AppState.trackCount)   // −1 = off, else PGM 0…127
    // Per-osc oscillator type (Phase 1): [track][osc] 0 = subtractive, 1 = wavetable. Driven by trackEngine.
    @Published var oscType: [[Int]] = (0..<AppState.trackCount).map { _ in [0, 0] }
    // Per-osc wavetable id (index into wavetableLibrary). Two slots so the touch strip can morph between them.
    @Published var oscWavetable: [[Int]] = (0..<AppState.trackCount).map { _ in [1, 2] }
    // Per-osc scan position 0…1 (Phase 1): morphs across a table's frames; modulatable like filter cutoff.
    @Published var oscScanPos: [[Double]] = (0..<AppState.trackCount).map { _ in [0.0, 0.0] }
    // Global wavetable library (Phase 4): curated (ids 1…8) + user-drawn (ids ≥100). Persists across sessions.
    @Published var wavetableLibrary: [Wavetable] = []
    @Published var drawnTableCount: Int = 0           // sequential counter for auto-naming "Table NN"
    // Live osc1↔osc2 morph value per track (touch strip), 0…1. 0.5 = even mix.
    @Published var oscMorph: [Double] = Array(repeating: 0.5, count: AppState.trackCount)
    // ---- v12 wavetable sound-design (per track, stamped onto both oscs at trigger) ----
    // UNISON: one-knob spread — two detuned/scan-offset side voices per osc. 0…100.
    @Published var oscUnison: [Double] = Array(repeating: 25, count: AppState.trackCount)
    // MOTION: bipolar per-note scan travel, 50 = off (scan sweeps away and back, triangle).
    @Published var oscWtMotion: [Double] = Array(repeating: 50, count: AppState.trackCount)
    // M RATE: scan travel rate, 0…100 → 0.05…8 Hz exponential.
    @Published var oscWtMotionRate: [Double] = Array(repeating: 35, count: AppState.trackCount)
    // ---- FILT page (engines 0/1; per track, stamped onto both oscs at trigger) ----
    // ENV: bipolar filter-env depth, 50 = off, full range ±5 octaves. 17 ≈ −3.3 oct is exactly the sweep the
    // engine always applied before this page existed (what older saves load with). New tracks start at 25
    // (−2.5 oct): the ANALOG voice's RC contour falls faster than the classic linear sweep, so the shallower
    // pluck keeps a fresh track's sustain as open as the classic default's (synth_lab voice.txt §1).
    @Published var filtEnvAmt: [Double] = Array(repeating: 25, count: AppState.trackCount)
    // F.DEC: filter-env time. < 2 = "=AMP" (follow each osc's amp decay — legacy), else 0.05…3.05 s.
    @Published var filtEnvDec: [Double] = Array(repeating: 0, count: AppState.trackCount)
    // VEL>FLT: velocity scales the env sweep (0 = legacy, velocity ignored by the filter).
    @Published var velFilt: [Double] = Array(repeating: 0, count: AppState.trackCount)
    // VEL>AMP: velocity → loudness amount (100 = legacy full scaling).
    @Published var velAmp: [Double] = Array(repeating: 100, count: AppState.trackCount)
    // ---- SUB voice (FILT page slots 4–7, SUB engine only; PolyharmoniconCore/AnalogVoice.swift) ----
    // VOICE: 1 = ANALOG (the Moog-informed voice), 0 = CLASSIC (the voice every earlier project was made with).
    // New tracks start ANALOG; projects and presets saved before this existed load CLASSIC and sound as saved.
    @Published var subVoice: [Int] = Array(repeating: 1, count: AppState.trackCount)
    // DRIVE: mixer level into the ladder (0…100). 40 ≈ clean-but-alive; 100 = the overdriven filter input.
    @Published var subDrive: [Double] = Array(repeating: 40, count: AppState.trackCount)
    // DETUNE: each oscillator is a free-running VCO pair; 0 = one VCO, 45 ≈ 5 ¢, 100 = 25 ¢ apart.
    @Published var subDetune: [Double] = Array(repeating: 45, count: AppState.trackCount)
    // ---- WAVE voice (FILT page slots 4–7, WAVE engine only; PolyharmoniconCore/WaveVoice.swift + WaveBank.swift) ----
    // VOICE: 1 = the new wavetable voice, 0 = CLASSIC (the voice every earlier project was made with). New tracks start on
    // the new voice; projects and presets saved before it existed load CLASSIC and sound as saved.
    @Published var wtVoice: [Int] = Array(repeating: 1, count: AppState.trackCount)
    // SCAN ENV: a note's trip through the table on the filter-envelope clock. Bipolar, 50 = off; above 50 the note
    // starts further along the table and settles to the SCAN knob, below 50 it starts behind it.
    @Published var wvScanEnv: [Double] = Array(repeating: 50, count: AppState.trackCount)
    // VEL>SCAN: playing harder starts further along the table and sweeps further (0 = velocity does not move the scan).
    @Published var wvVelScan: [Double] = Array(repeating: 40, count: AppState.trackCount)
    // CHARACTER: 0 = liquid (frames blend), 100 = stepped (frames switch, at the start of a cycle).
    @Published var wvCharacter: [Double] = Array(repeating: 0, count: AppState.trackCount)

    // ---- Arpeggiator (ARP page; melodic + chord + MIDI OUT tracks, per track) ----
    static let arpModeNames = ["OFF", "UP", "DOWN", "UP-DN", "PLAYED", "PEDAL", "WALK", "CONV", "RND"]
    static let arpRateNames = ["1/4", "1/8", "1/8T", "1/16", "1/16T", "1/32"]
    static let arpRateSteps: [Double] = [4, 2, 4.0 / 3.0, 1, 2.0 / 3.0, 0.5]   // in 16th steps
    @Published var arpMode: [Int] = Array(repeating: 0, count: AppState.trackCount)      // 0 = OFF
    @Published var arpRate: [Int] = Array(repeating: 3, count: AppState.trackCount)      // default 1/16
    @Published var arpRange: [Int] = Array(repeating: 1, count: AppState.trackCount)     // octaves 1…4
    @Published var arpGate: [Double] = Array(repeating: 55, count: AppState.trackCount)  // % of the interval (…150)
    @Published var arpPulse: [Double] = Array(repeating: 100, count: AppState.trackCount)   // euclid hits (100 = all)
    @Published var arpChance: [Double] = Array(repeating: 100, count: AppState.trackCount)  // per-hit odds (seeded)
    @Published var arpAccent: [Double] = Array(repeating: 0, count: AppState.trackCount)    // velocity contour depth
    @Published var arpSpice: [Double] = Array(repeating: 0, count: AppState.trackCount)     // scale-safe substitutions

    /// One note the arp can deal. Scale-degree entries (sequencer) resolve pitch at fire time so
    /// FOLLOW/scale changes track; fixed-freq entries carry chord voicings, live pads, MIDI in.
    struct ArpNote {
        var degree: Int? = nil
        var oct: Int = 0
        var freq: Double = 0
        var vel: Double = 0.8
        var expiry: Int = -1    // steps left; -1 = held by gateId; -2 = chord-sustained (until next)
        var gateId: Int = 0
        var order: Int = 0      // arrival order (PLAYED mode)
    }
    private var arpPool: [[ArpNote]] = Array(repeating: [], count: AppState.trackCount)
    private var arpSlot = Array(repeating: 0, count: AppState.trackCount)      // hit-slot counter (rhythm + melody walk)
    private var arpPhase = Array(repeating: 0.0, count: AppState.trackCount)   // steps until the next hit in the window
    var arpWalkPos = Array(repeating: 0, count: AppState.trackCount)
    private var arpOrderSeq = Array(repeating: 0, count: AppState.trackCount)
    private var arpFiring = false                            // arp's own fires bypass live capture
    var stripRideValue = Array(repeating: 0.0, count: AppState.trackCount)     // RIDE strip intensity 0…1 (0 = off)
    var stripScrubPos = Array(repeating: -1.0, count: AppState.trackCount)     // SCRUB strip 0…1 (1 = top); -1 = off
    // Cache: WavetableData (flattened, audio-thread-safe) keyed by table id. Rebuilt when the library changes.
    private var wtDataCache: [Int: WavetableData] = [:]
    // WaveBank (the new voice's band-limited bank), built on first use — ~2 ms per factory table, off the render thread.
    private var wbCache: [Int: WaveBank] = [:]

    // ---- M2DX-Core FM engine (trackEngine == 4) ----
    @Published var fmParams: [FMTrackParams] = (0..<AppState.trackCount).map { _ in FMTrackParams() }
    /// DRONE (engine 6) knobs per track. Session-only bookkeeping for the drone lives beside it.
    @Published var droneParams: [DroneTrackParams] = Array(repeating: DroneTrackParams(), count: AppState.trackCount)
    var droneNewest: ChordSource? = nil                     // the newest chord source (FOLLOW's voicing)
    var droneClimbPending = 0                               // a climb row move waiting for its chord (±1)
    var droneLastChord: [DroneChord] = Array(repeating: DroneChord(), count: AppState.trackCount)
    var droneRouteMask: UInt32 = 0                          // which tracks the render thread was last told are DRONE
    var droneLeadPrev: [Double?] = Array(repeating: nil, count: AppState.trackCount)   // LEAD: the previous note asked for (tie-breaks)

    // ---- v6 granular engine (trackEngine == 3) ----
    // Source buffer = the track's slot-0 sample (reuses the sampler library + serialization).
    // The eight grain params are stored in 0…100 knob space so they ride the existing KnobView /
    // moddedParam (LFO) plumbing; they convert to real units at push time (see granConfig).
    @Published var granGrainSize: [Double] = Array(repeating: 23, count: AppState.trackCount)   // → ~120 ms
    @Published var granDensity:   [Double] = Array(repeating: 31, count: AppState.trackCount)   // → ~320 Hz
    @Published var granJitter:    [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → spawn-clock randomisation 0…1
    @Published var granWidth:     [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → per-grain stereo scatter 0…1
    @Published var granFeedback:  [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → 0…1 corruption (grains re-eat past output)
    @Published var granPitchRand: [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → 0…12 semitones / transpose probability
    @Published var granMode:      [Int]    = Array(repeating: 0,  count: AppState.trackCount)   // 0=Fwd 1=Rev 2=Alt (toggle)
    @Published var granReverse:   [Bool]   = Array(repeating: false, count: AppState.trackCount)
    @Published var granularPitchRatio: [Double] = Array(repeating: 1.0, count: AppState.trackCount)
    var granScrub: [Double] = Array(repeating: 0.0, count: AppState.trackCount)                 // touch-strip playhead 0…1 (not @Published: perf)
    // Texture-track extras (full-quality granular). All in 0…100 knob space like the params above.
    @Published var granSpray:     [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → position randomisation 0…1 of buffer
    @Published var granAttack:    [Double] = Array(repeating: 6,  count: AppState.trackCount)   // → texture fade-in, 0…2 s
    @Published var granRelease:   [Double] = Array(repeating: 30, count: AppState.trackCount)   // → texture fade-out, 0…4 s
    @Published var granMix:       [Double] = Array(repeating: 100, count: AppState.trackCount)  // → dry/wet, 0…1 (100 = full wet)
    @Published var granRate:      [Double] = Array(repeating: 50, count: AppState.trackCount)   // → playhead crawl −2…+2× (50 = frozen)
    @Published var granWindow:    [Double] = Array(repeating: 50, count: AppState.trackCount)   // → grain shape: swell…Hann…percussive
    @Published var granFilter:    [Double] = Array(repeating: 0,  count: AppState.trackCount)   // → per-grain lowpass cutoff scatter
    @Published var granScatter:   [Int]    = Array(repeating: 0,  count: AppState.trackCount)   // pitch scatter: 0=FREE 1=±OCT 2=OCT+5 3=±2OCT 4=KEY
    // LIVE granular source: 0 = the loaded sample; 1…8 = granulate that track's output live.
    @Published var granSource:    [Int]    = Array(repeating: 0,  count: AppState.trackCount)
    @Published var granFrozen:    [Bool]   = Array(repeating: false, count: AppState.trackCount)   // live ring latched as a loop
    // ---- QUANTA voice (melodic GRAN; PolyharmoniconCore/GranularQuanta.swift) ----
    // VOICE: 1 = QUANTA, 0 = CLASSIC (the granular engine every earlier project was made with). New tracks start on QUANTA;
    // projects and presets saved before it existed load CLASSIC and sound as saved. QUANTA keeps its own copies of the controls
    // whose meaning differs (all 0…100 knob space) so switching voice never disturbs the other voice's settings.
    @Published var granVoice: [Int]    = Array(repeating: 1, count: AppState.trackCount)
    @Published var qDens:     [Double] = Array(repeating: 96, count: AppState.trackCount)   // sparse grains … texture … (≥ ~92) clock locked to the key
    @Published var qGrain:    [Double] = Array(repeating: 30, count: AppState.trackCount)   // grain length (periods when locked, 4…500 ms when free)
    @Published var qSpray:    [Double] = Array(repeating: 0,  count: AppState.trackCount)   // playhead blur in source time, 3 ms … 8 s
    @Published var qTime:     [Double] = Array(repeating: 75, count: AppState.trackCount)   // playhead speed −2…+2×, 50 = frozen, 75 = natural speed
    @Published var qShift:    [Double] = Array(repeating: 50, count: AppState.trackCount)   // ±24 semitones, 50 = 0 (what the grains contain)
    @Published var qChaos:    [Double] = Array(repeating: 0,  count: AppState.trackCount)   // clock jitter + pitch fuzz + grain-length scatter
    @Published var qTone:     [Double] = Array(repeating: 0,  count: AppState.trackCount)   // voice low-pass, 0 = open
    @Published var qVelPos:   [Double] = Array(repeating: 50, count: AppState.trackCount)   // velocity moves the note's start in the material (bipolar)
    @Published var qTouch:    [Double] = Array(repeating: 40, count: AppState.trackCount)   // velocity → grain length / window / brightness
    var granSourceKey: [String] = Array(repeating: "", count: AppState.trackCount)         // what the engine was last handed (trim / sample / rate)
    var granSourceGen: [Int] = Array(repeating: 0, count: AppState.trackCount)
    // Selected Texture preset per track (−1 = none yet). Bottom PLAY row picks one of 8 scenes.
    @Published var texturePreset: [Int] = Array(repeating: -1, count: AppState.trackCount)
    // True after the user moves the 2D performance surface; blocks automation + preset reload
    // from overwriting live scrub/density until the next preset scene is chosen.
    var texPerformLatched: [Bool] = Array(repeating: false, count: AppState.trackCount)

    // ---- Phase 4 library browser ----
    @Published var libraryOpen: Bool = false

    // ---- Phase 2 drawing canvas state ----
    @Published var drawingOpen: Bool = false
    // strokes per frame: [frame][stroke][point] in canvas coordinates (set by the canvas on finish-stroke).
    @Published var drawFrames: [[[CGPoint]]] = [[]]
    @Published var drawActiveFrame: Int = 0
    @Published var drawCanvasSize: CGSize = .zero
    var drawTarget: (track: Int, osc: Int) = (0, 0)
    var drawEditingId: Int? = nil          // non-nil => overwriting an existing drawn table
    // Pencil / touch drawing methods live in AppState+Drawing.swift.

    init() {
        seedWavetableLibraryIfNeeded()
        startWaveLiveTimer()
        pushGains(); pushPan(); pushMorph()
        SynthEngine.shared.setSelectedTrack(track)
        setupMIDI()
    }

    // MARK: - Wavetable library

    func seedWavetableLibraryIfNeeded() {
        loadWavetableLibrary()
        if wavetableLibrary.isEmpty {
            wavetableLibrary = CuratedWavetables.build()
            saveWavetableLibrary()
        } else {
            // Append any curated tables this build added (v12 grew the set 8 → 16) — existing
            // curated entries and drawn tables are left untouched so nothing changes sound.
            let have = Set(wavetableLibrary.map { $0.id })
            let missing = CuratedWavetables.build().filter { !have.contains($0.id) }
            if !missing.isEmpty {
                let at = (wavetableLibrary.lastIndex { $0.isCurated }).map { $0 + 1 } ?? 0
                wavetableLibrary.insert(contentsOf: missing, at: at)
                saveWavetableLibrary()
            }
        }
        rebuildWavetableCache()
    }

    func rebuildWavetableCache() {
        var cache: [Int: WavetableData] = [:]
        for wt in wavetableLibrary { cache[wt.id] = WavetableData(wt) }
        wtDataCache = cache
        wbCache = [:]
    }

    func wavetable(_ id: Int) -> Wavetable? { wavetableLibrary.first { $0.id == id } }
    func wavetableData(_ id: Int) -> WavetableData? { wtDataCache[id] }
    func waveBank(_ id: Int) -> WaveBank? {
        if let b = wbCache[id] { return b }
        guard let wt = wavetable(id) else { return nil }
        let b = WaveBank(wt)
        wbCache[id] = b
        return b
    }

    /// Insert a freshly-drawn (already band-limited) table, auto-named, and persist. Returns its id.
    @discardableResult
    func addDrawnTable(frames: [[Float]]) -> Int {
        drawnTableCount += 1
        let id = max(99, (wavetableLibrary.map { $0.id }.max() ?? 99)) + 1
        let name = String(format: "Table %02d", drawnTableCount)
        let wt = Wavetable(id: id, name: name, frames: frames, isCurated: false,
                           dateDrawn: Date().timeIntervalSince1970)
        wavetableLibrary.append(wt)
        wtDataCache[id] = WavetableData(wt); wbCache[id] = nil
        saveWavetableLibrary()
        return id
    }

    /// Overwrite an existing (non-curated) table's frames — edit overwrites in place (Phase 4 locked).
    func overwriteTable(id: Int, frames: [[Float]]) {
        guard let idx = wavetableLibrary.firstIndex(where: { $0.id == id }), !wavetableLibrary[idx].isCurated else { return }
        wavetableLibrary[idx].frames = frames
        wavetableLibrary[idx].dateDrawn = Date().timeIntervalSince1970
        wtDataCache[id] = WavetableData(wavetableLibrary[idx]); wbCache[id] = nil
        saveWavetableLibrary()
    }

    func renameTable(id: Int, to name: String) {
        guard let idx = wavetableLibrary.firstIndex(where: { $0.id == id }), !wavetableLibrary[idx].isCurated else { return }
        wavetableLibrary[idx].name = name
        saveWavetableLibrary()
    }

    func deleteTable(id: Int) {
        guard let idx = wavetableLibrary.firstIndex(where: { $0.id == id }), !wavetableLibrary[idx].isCurated else { return }
        wavetableLibrary.remove(at: idx)
        wtDataCache[id] = nil; wbCache[id] = nil
        // Any osc pointing at the deleted table falls back to the first curated table.
        let fallback = wavetableLibrary.first?.id ?? 1
        for t in 0..<AppState.trackCount { for o in 0..<2 where oscWavetable[t][o] == id { oscWavetable[t][o] = fallback } }
        saveWavetableLibrary()
    }

    private func saveWavetableLibrary() {
        // Persist only user-drawn tables; curated are rebuilt from code each launch (keeps storage small).
        let drawn = wavetableLibrary.filter { !$0.isCurated }
        if let data = try? JSONEncoder().encode(drawn) {
            UserDefaults.standard.set(data, forKey: "polyharmonicon.wavetables")
            UserDefaults.standard.set(drawnTableCount, forKey: "polyharmonicon.wavetables.count")
        }
    }

    private func loadWavetableLibrary() {
        drawnTableCount = UserDefaults.standard.integer(forKey: "polyharmonicon.wavetables.count")
        wavetableLibrary = CuratedWavetables.build()
        if let data = UserDefaults.standard.data(forKey: "polyharmonicon.wavetables"),
           let drawn = try? JSONDecoder().decode([Wavetable].self, from: data) {
            wavetableLibrary.append(contentsOf: drawn)
        }
    }

    /// Push the per-track osc1↔osc2 morph weights to the audio engine.
    func pushMorph() { SynthEngine.shared.setTrackMorph(oscMorph.map { Float($0) }) }

    /// Touch-strip SCAN (wavetable): finger height sweeps BOTH oscs' table scan position
    /// (top = 100%). Parameter-only — it never fires notes, so it can't fight the STRUM
    /// harp for voices; new/sequenced notes pick the position up at trigger, exactly like
    /// the SCAN encoders.
    func wavetableScan(_ frac: CGFloat) {
        let t = track
        guard trackEngine[t] == 1 else { return }
        let v = Double(min(1, max(0, 1 - frac)))
        oscScanPos[t][0] = v; oscScanPos[t][1] = v
        objectWillChange.send()
        pushTrackWave(t)
    }

    /// Touch-strip morph (Phase 5, wavetable melodic): vertical position 0…1 → osc1↔osc2 crossfade.
    /// Top (frac≈0) = 100% Osc1, bottom (frac≈1) = 100% Osc2.
    func wavetableMorph(_ frac: CGFloat) {
        let t = track
        oscMorph[t] = Double(min(1, max(0, frac)))
        pushMorph()
    }

    /// Phase 5 engine picker: set a track's engine and keep `oscType` consistent for both slots.
    // MARK: - Track engine & type

    func setTrackEngine(_ t: Int, _ engine: Int) {
        let old = trackEngine[t]
        if old == 5 && engine != 5 { midiPanic(t) }   // leaving MIDI OUT: silence the external instrument
        trackEngine[t] = engine
        let wt = engine == 1 ? 1 : 0
        oscType[t][0] = wt; oscType[t][1] = wt
        // Sampler engine routes through the existing sampler path; ensure a slot-0 sample expectation
        // is left to the sample library UI. Reset morph to centre when leaving wavetable.
        if engine != 1 { oscMorph[t] = 0.5; pushMorph() }
        // Granular: feed the grainer the current slot-0 buffer and push live params. Switching away
        // pushes an inactive config so the texture stops.
        if engine == 3 {
            pushGranularBuffer(t)
        } else if old == 3 {
            SynthEngine.shared.setGranularBuffer(track: t, buffer: [], srRatio: 1)
        }
        if engine == 4 { pushFM() }
        pushGranular()
        syncSamplerRouting(t)
        objectWillChange.send()
    }

    /// Engine selection is authoritative for the sampler: only a melodic track on SMPL may trigger it (drum tracks use the one-shot kit path).
    /// Leaving SMPL releases the track's sounding sample voices naturally (their own release tails — no click, nothing hangs) and drops note-ons already queued.
    func syncSamplerRouting(_ t: Int) {
        guard t >= 0, t < AppState.trackCount else { return }
        SynthEngine.shared.setSamplerRouted(track: t, routed: trackTypes[t] == "drum" || trackEngine[t] == 2)
    }

    /// True when track `t` is the dedicated Texture (granular) track type.
    func isTexture(_ t: Int) -> Bool { trackTypes[t] == "texture" }

    /// Set a track's type, keeping the internal granular engine flag in sync. Texture is implemented
    /// on top of trackEngine==3 (granular); leaving the texture type resets to SUB (the melodic GRAN
    /// synth is then one engine-picker turn away). Follow is forced off — texture is not a melodic voice.
    func setTrackType(_ t: Int, _ newType: String) {
        guard trackTypes[t] != newType else { return }
        if trackTypes[t] == "chord" { releaseChordGate(t); dropChordSource(t) }
        trackTypes[t] = newType
        armedDrumLane = nil
        if newType == "texture" {
            follow[t] = false
            if trackEngine[t] != 3 { setTrackEngine(t, 3) }
            else { pushGranularBuffer(t); pushGranular() }
            if texturePreset[t] < 0 { loadTexturePreset(t, 0) }   // first entry → seed a default scene
        } else if trackEngine[t] == 3 {
            setTrackEngine(t, 0)
        }
        syncSamplerRouting(t)
        objectWillChange.send()
    }

    // ---- sequencer state ----
    @Published var seqs: [[[Bool]]] =
        Array(repeating: Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    @Published var seqLength: [Int]  = Array(repeating: 64, count: AppState.trackCount)
    @Published var seqPage: [Int]    = Array(repeating: 0, count: AppState.trackCount)
    @Published var seqPlayDir: [Int] = Array(repeating: 0, count: AppState.trackCount)
    @Published var seqProb: [Int]    = Array(repeating: 100, count: AppState.trackCount)
    @Published var seqMutation: [Int] = Array(repeating: 0, count: AppState.trackCount)   // encoder 8 (now live)
    @Published var seqSpread: [Int]   = Array(repeating: 0, count: AppState.trackCount)   // SPREAD (SHIFT layer): per-note stereo scatter, 0 = centred
    @Published var seqRepeats: [Int]  = Array(repeating: 0, count: AppState.trackCount)   // legacy; ratchet now uses probRatchet
    @Published var seqSwing: [Int]    = Array(repeating: 0, count: AppState.trackCount)   // structural (SHIFT layer)

    // ---- generative sequencer (Phase 3) ----
    // Universal Zero Rule: every probability defaults to 0 == pattern plays exactly as authored.
    @Published var seqVel: [[[Double]]] =
        Array(repeating: Array(repeating: Array(repeating: 0.7, count: 64), count: AppState.laneRows), count: AppState.trackCount) // mid velocity
    // Per-step octave offset (parallel to seqs), so pick-and-place preserves the octave the note
    // was played in — the 8 grid rows only encode the scale degree, not which octave.
    @Published var seqOct: [[[Int]]] =
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    // Per-step micro-timing: 0 = on the grid, 1…75 = push (delay) that hit by that % of a step.
    // Late-only by design — rushing a hit would need one-step clock lookahead, which doesn't mix
    // with the generative walk (random/ping-pong/mutation can't know the next column in advance).
    // Units: AppState.nudgeUnit per percent of a step (fine resolution for the desktop roll's micro-timing;
    // saves written before nudgeUnit existed are percent and are scaled on load).
    static let nudgeUnit = 10
    static func nudgeText(_ n: Int) -> String {
        n % nudgeUnit == 0 ? "\(n / nudgeUnit)" : String(format: "%.1f", Double(n) / Double(nudgeUnit))
    }
    @Published var seqNudge: [[[Int]]] =
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    // Per-step gate length in steps: 0 = AUTO (one-shot, note rings out its own envelope),
    // 1…64 = hold the note gated that many steps then release. Live recording writes the
    // measured hold; the p-lock LEN encoder edits it.
    @Published var seqGate: [[[Int]]] =
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    // Per-step accidental in semitones (−2…+2) on top of the scale degree — lets a chromatic pad
    // or a borrowed-chord strum tone be recorded exactly on the in-scale grid. 0 = in scale.
    @Published var seqSemi: [[[Int]]] =
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    // ---- generative v2 (all default OFF — Universal Zero Rule) ----
    // Per-step condition override: 0 = inherit lane/track, 1…9 = condNames index + 1.
    @Published var seqStepCond: [[[Int]]] =
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    @Published var seqMutReset: [Int] = Array(repeating: 0, count: AppState.trackCount)  // loops between mutation-home restores
    @Published var probTime: [Int] = Array(repeating: 0, count: AppState.trackCount)     // HUMAN: random late push, ≤25% step
    @Published var dicePeriod: Int = 0                                 // 0 = FREE; else a variation repeats N loops
    var projectSeed: UInt64 = UInt64.random(in: UInt64.min...UInt64.max)
    // Euclid knob state per [track][lane] (melodic uses the last-played row's slot). -1 = untouched.
    @Published var euclidHits: [[Int]] = Array(repeating: Array(repeating: -1, count: AppState.laneRows), count: AppState.trackCount)
    @Published var euclidRot: [[Int]] = Array(repeating: Array(repeating: 0, count: AppState.laneRows), count: AppState.trackCount)
    // ---- generative v3: DRIFT / TRANSFORM / GENERATE / DERIVE / dimension loops (research: linux/GENERATIVE_SEQUENCING_RESEARCH.md) ----
    /// 0 = a project saved before the overhaul: MUTATION stays the old per-loop toggle (its bugs fixed, its character kept).
    /// 1 = DRIFT: role-aware, tethered, never overwrites the authored pattern. New projects start here.
    @Published var driftEra = 1
    @Published var driftTether: [Int] = Array(repeating: 3, count: AppState.trackCount)        // 0…5 → GenDrift.gravities (FREE … HOME)
    @Published var genLock: [Int] = Array(repeating: 0, count: AppState.trackCount)            // GenLocks raw value per track: PITCH 1 · RHYTHM 2 · VELOCITY 4
    @Published var genRoleSel: [Int] = Array(repeating: 0, count: AppState.trackCount)         // 0 auto · 1 bass · 2 melody
    @Published var genComplexity = 50                                        // GENERATE dials (0…100)
    @Published var genDensity = 60
    @Published var genSync = 40
    var generateCount = 0                                                    // GENERATE is a seeded series: each press is the next roll
    @Published var pitchLoop: [Int] = Array(repeating: 0, count: AppState.trackCount)          // notes in the pitch cycle; 0 = pitch follows the rhythm
    @Published var accentLoop: [Int] = Array(repeating: 0, count: AppState.trackCount)         // notes in the accent cycle
    @Published var deriveLink: [DeriveLink?] = Array(repeating: nil, count: AppState.trackCount)
    var legacyHome: [Int: TrackGrid] = [:]                                   // legacy MUT HOME per (pattern × 8 + track): the complete pre-drift track
    var driftRun: [DriftRun?] = Array(repeating: nil, count: AppState.trackCount)              // the live drifted phrase + its sparse view per track (session only)
    var driftSessionSeed: UInt64 = 0                                         // FREE: a fresh drift seed each PLAY
    var pitchCursor = Array(repeating: 0, count: AppState.trackCount)                          // onsets fired so far (the pitch / accent cycles phase against the rhythm)
    var accentCursor = Array(repeating: 0, count: AppState.trackCount)
    var pitchSeqCache: [[PitchCell]?] = Array(repeating: nil, count: AppState.trackCount)
    var accentSeqCache: [[Double]?] = Array(repeating: nil, count: AppState.trackCount)
    var patternVisitBase = Array(repeating: 0, count: AppState.trackCount)                     // loopCount at the last pattern change (the '1ST' condition re-arms)
    var dirCounter = Array(repeating: 0, count: AppState.trackCount)                           // RND / WALK direction draws (seeded under DICE)
    /// Notes the player has PINNED ("don't touch this"): cell keys (row × 64 + step) per (pattern × 8 + track). They live on the grid, are saved with the project,
    /// and are protected from DRIFT, MUTATE and THIN exactly like the machine's own anchors.
    var pins: [Int: Set<Int>] = [:]
    var euclidSource: [Int: [GenNote]] = [:]                                 // the notes a Euclid gesture re-times (captured when the gesture starts)
    var loopLogFilling: [[LoopHit]] = Array(repeating: [], count: AppState.trackCount)   // resolved fires, current loop
    var loopLogDone: [[LoopHit]] = Array(repeating: [], count: AppState.trackCount)      // last completed loop
    var lastEuclidTouch = Date.distantPast                             // one undo per euclid gesture
    @Published var probTrig: [Int]     = Array(repeating: 0, count: AppState.trackCount)  // encoder 2 — chance a step DROPS
    @Published var probVelocity: [Int] = Array(repeating: 0, count: AppState.trackCount)  // encoder 3 — velocity jitter cap
    @Published var probOctave: [Int]   = Array(repeating: 0, count: AppState.trackCount)  // encoder 4 — ±1 octave chance
    @Published var probNote: [Int]     = Array(repeating: 0, count: AppState.trackCount)  // encoder 5 — zone index 0..4
    @Published var probRatchet: [Int]  = Array(repeating: 0, count: AppState.trackCount)  // encoder 6 — ratchet gate + count
    @Published var seqCondition: [Int] = Array(repeating: 0, count: AppState.trackCount)  // encoder 7 — rule index 0..6
    @Published var drumProb: [[DrumLaneProb]] =
        (0..<AppState.trackCount).map { _ in (0..<AppState.laneRows).map { _ in DrumLaneProb() } }        // [track][voice]
    @Published var armedDrumLane: Int? = nil                            // which drum lane the encoders edit
    // v9 SEQ hold-to-edit (Elektron p-lock): a held melodic step retargets the encoders to that
    // step's velocity/octave until release. nil = normal GEN editing.
    @Published var heldStep: StepRef? = nil
    @Published var latchedStep: StepRef? = nil
    @Published var seqPolyMode: [Bool] = Array(repeating: false, count: AppState.trackCount)
    @Published var stepRecordActive: [Bool] = Array(repeating: false, count: AppState.trackCount)
    
    private var stepRecordNotesBuffer: [Int: (pitchRow: Int, oct: Int)] = [:]
    private var stepRecordTimer: Timer? = nil
    
    private var lastStepPressTime: Date? = nil
    private var lastStepPressRef: StepRef? = nil
    private var doubleTapRestoreSeqState: Bool? = nil
    private var doubleTapRestoreOctState: Int? = nil
    private var doubleTapRestoreChordState: ChordRef? = nil

    private var stepPressStart: Date? = nil
    private var stepPressWasOn = false
    private var stepWasProgrammedDuringHold = false
    var loopCount: [Int] = Array(repeating: 0, count: AppState.trackCount)        // loops elapsed per track (conditions/mutation)

    @Published var playing = false {
        // A running groove must not die to auto-lock; every transport change flows through here.
        didSet {
#if canImport(UIKit)
            UIApplication.shared.isIdleTimerDisabled = playing
#endif
        }
    }
    @Published var recording = false
    @Published var playCol: [Int] = Array(repeating: -1, count: AppState.trackCount)

    // ---- oscilloscope (frozen snapshot of the last triggered synth voice) ----
    @Published var scopeSnap: ScopeSnapshot? = nil
    private var scopeCounter = 0
    // MARK: - SOUND page — params, encoders, readouts

    func captureScope(_ track: Int) {
        guard mode == .SOUND, track == self.track, trackTypes[track] != "drum" else { return }
        scopeCounter += 1
        scopeSnap = ScopeSnapshot(osc1: tracks[track].osc1, osc2: tracks[track].osc2, id: scopeCounter)
    }

    // ---- heads-up readout (4×2, mirrors the 8-knob grid) ----
    /// Name + value for knob `i` (0–7) in the active mode/page. Single source of truth for the
    /// display's heads-up block: "look up at the screen, the knob beneath it does the thing."
    // ---- v9 ENGINE group (encoder-driven track-defining controls; single page) ----
    static let engineTypeOrder = ["melodic", "chord", "drum", "texture"]
    static let engineNames = ["SUB", "WAVE", "SMPL", "LFM"]   // LFM = M2DX-Core LostFrequencyModulator
    static let melodicEngineOrder = [0, 1, 2, 3, 4, 6, 5]   // UI encoder order (3 = granular synth, 6 = DRONE)
    /// Display label for a melodic engine id (handles the non-contiguous ids 4 = FM, 5 = MIDI OUT).
    static func engineLabel(_ e: Int) -> String {
        switch e {
        case 3: return "GRAN"
        case 4: return "LFM"
        case 5: return "MIDI"
        case 6: return "DRONE"
        default: return engineNames[min(2, max(0, e))]
        }
    }

    /// Display mirror for the ENGINE group's 8 encoder slots (slot i → display cell i).
    func engineReadout(_ i: Int) -> (name: String, value: String) {
        let t = track
        switch i {
        case 0: return ("TYPE", trackTypes[t].uppercased())
        case 1:
            if trackTypes[t] == "texture" { return ("ENGINE", "—") }
            return ("ENGINE", AppState.engineLabel(trackEngine[t]))
        case 2:
            if trackTypes[t] == "chord" {
                return ("STRUM →", strumDest[t] < 0 ? "SELF" : "T\(strumDest[t] + 1)")
            }
            return trackTypes[t] == "melodic" ? ("CHROMATIC", chromatic[t] ? "ON" : "OFF")
                                              : ("CHROMATIC", "—")
        case 3:
            if trackTypes[t] == "chord" { return ("PAD", chordPadSilent[t] ? "SELECT" : "SOUND") }
            if trackTypes[t] != "melodic" { return ("FOLLOW", "—") }
            if !follow[t] { return ("FOLLOW", "OFF") }
            return ("FOLLOW", AppState.followModeName(followMode[t]))
        case 4: return ("STRIP", stripModeName(t))
        case 5: return trackTypes[t] == "chord" ? ("VOICE", chordVoiceLead[t] ? "SMOOTH" : "ROOT")
                                                : ("VOICE", "—")
        case 6: return trackTypes[t] == "chord" ? ("GATE", chordSustain[t] ? "HOLD" : "STAB")
                                                : ("GATE", "—")
        case 7: return trackTypes[t] == "chord" ? ("STRUM", chordStrum[t] == 0 ? "OFF" : "\(chordStrum[t])")
                                                : ("STRUM", "—")
        default: return ("—", "")
        }
    }

    /// Normalised 0…100 knob value for the ENGINE group's slot i (for the encoder arc).
    func engineValue(_ i: Int) -> Double {
        let t = track
        switch i {
        case 0: return Double((AppState.engineTypeOrder.firstIndex(of: trackTypes[t]) ?? 0)) / 3 * 100
        case 1:
            guard trackTypes[t] != "texture" else { return 0 }
            let idx = AppState.melodicEngineOrder.firstIndex(of: trackEngine[t]) ?? 0
            return Double(idx) / Double(max(1, AppState.melodicEngineOrder.count - 1)) * 100
        case 2:
            if trackTypes[t] == "chord" {
                let opts = strumDestOptions(t)
                let idx = opts.firstIndex(of: strumDest[t]) ?? 0
                return opts.count > 1 ? Double(idx) / Double(opts.count - 1) * 100 : 0
            }
            return chromatic[t] ? 100 : 0
        case 3:
            if trackTypes[t] == "chord" { return chordPadSilent[t] ? 100 : 0 }
            if !follow[t] { return 0 }
            return followMode[t] == 0 ? 37.5 : followMode[t] == 2 ? 62.5 : 87.5
        case 4:
            let n = stripModeOptions(t).count
            return n > 1 ? Double(min(stripMode[t], n - 1)) / Double(n - 1) * 100 : 0
        case 5: return chordVoiceLead[t] ? 100 : 0
        case 6: return chordSustain[t] ? 100 : 0
        case 7: return Double(chordStrum[t])
        default: return 0
        }
    }

    /// Apply an encoder turn on the ENGINE group's slot i. Type & engine are instant reconfigurers.
    func applyEngineEncoder(_ i: Int, _ nb: Double) {
        let t = track
        switch i {
        case 0:
            let idx = min(3, max(0, Int(nb / 100 * 4)))
            let nt = AppState.engineTypeOrder[idx]
            if trackTypes[t] != nt { setTrackType(t, nt)
                showOverlay("TRK \(t + 1) TYPE", nt.uppercased()) }
        case 1:
            guard trackTypes[t] != "texture" else { return }   // texture has no user-facing engine choice
            let pick = min(AppState.melodicEngineOrder.count - 1,
                           max(0, Int(nb / 100 * Double(AppState.melodicEngineOrder.count))))
            let idx = AppState.melodicEngineOrder[pick]
            if trackEngine[t] != idx {
                setTrackEngine(t, idx)
                showOverlay("ENGINE", AppState.engineLabel(idx))
            }
        case 2:
            if trackTypes[t] == "chord" {
                let opts = strumDestOptions(t)
                let pick = opts[min(opts.count - 1, max(0, Int(nb / 100 * Double(opts.count))))]
                if strumDest[t] != pick {
                    stripHarpRelease()                  // don't strand notes held on the old target
                    strumDest[t] = pick
                    showOverlay("STRUM →", pick < 0 ? "SELF" : "T\(pick + 1)")
                }
                return
            }
            guard trackTypes[t] == "melodic" else { return }
            chromatic[t] = nb > 50; showOverlay("CHROMATIC", chromatic[t] ? "ON" : "OFF")
        case 3:
            if trackTypes[t] == "chord" {
                chordPadSilent[t] = nb > 50
                showOverlay("PAD", chordPadSilent[t] ? "SELECT" : "SOUND")
                return
            }
            guard trackTypes[t] == "melodic" else { return }
            if nb < 25 {
                follow[t] = false
                showOverlay("FOLLOW", "OFF")
            } else {
                follow[t] = true
                followMode[t] = nb < 50 ? 0 : nb < 75 ? 2 : 1       // SNAP · LINE · TRANSPOSE
                showOverlay("FOLLOW", AppState.followModeName(followMode[t], long: true))
            }
            resetFollowMemory()
        case 4:
            let opts = stripModeOptions(t)
            guard opts.count > 1 else { return }
            let idx = min(opts.count - 1, max(0, Int(nb / 100 * Double(opts.count))))
            if stripMode[t] != idx {
                if stripModeName(t) == "ROLL" { stripRollEnd() }   // leaving ROLL mid-arm
                stripMode[t] = idx
                stripModValue[t] = 0
                showOverlay("STRIP", opts[idx])
            }
        case 5:
            guard trackTypes[t] == "chord" else { return }
            chordVoiceLead[t] = nb > 50
            showOverlay("VOICE", chordVoiceLead[t] ? "SMOOTH" : "ROOT")
        case 6:
            guard trackTypes[t] == "chord" else { return }
            chordSustain[t] = nb > 50
            if !chordSustain[t] { releaseChordGate(t) }
            showOverlay("GATE", chordSustain[t] ? "HOLD" : "STAB")
        case 7:
            guard trackTypes[t] == "chord" else { return }
            chordStrum[t] = min(100, max(0, Int(nb.rounded())))
            showOverlay("STRUM", chordStrum[t] == 0 ? "OFF" : "\(chordStrum[t])")
        default: break
        }
    }

    // ---- v9 SOUND group (paged encoders) ----
    // Subtractive (engine 0) + Wavetable (engine 1) melodic/chord are encoder-driven across pages.
    // Drum / Sampler / Granular keep their overlay editors (migrated in a later sub-phase).
    static let soundKeys   = ["waveform", "octave", "filter", "resonance"]
    static let soundADSR   = ["attack", "decay", "sustain", "release"]
    static let drumKeys    = ["pitch", "decay", "punch", "noise"]
    static let granKeys    = ["grainSize", "density", "jitter", "width", "feedback", "pitchRand"]
    static let granLabels  = ["GRAIN", "DENS", "JITTER", "WIDTH", "FDBK", "PITCH"]
    static let granScatterNames = ["FREE", "±OCT", "OCT+5", "±2OCT", "KEY"]
    /// OPS page (mk2 macro surface): the eight musical movers. TONE is the star —
    /// sine → clang on one knob; ALGO / COLOR / MIX expose the engine's routing,
    /// waveshaping and Y-tap that the old layout never surfaced.
    static let fmOpKeys    = ["fmTone", "ratio", "algo", "color", "feedback", "outMix", "detune", "haunt"]
    static let fmOpLabels  = ["TONE", "RATIO", "ALGO", "COLOR", "FDBK", "MIX", "DTUN", "HAUNT"]
    static let fmOpsSlotKeys   = fmOpKeys
    static let fmOpsSlotLabels = fmOpLabels
    /// MOD page: mod envelope + operator level trims.
    static let fmModSlotKeys   = ["modAttack", "modDecay", "modSustain", "modRelease",
                                  "carrierLevel", "modLevel", "strike", "touch"]
    static let fmModSlotLabels = ["M ATK", "M DEC", "M SUS", "M REL",
                                  "C LVL", "M LVL", "STRIKE", "TOUCH"]
    /// ADSR page (FM): amp envelope + mod envelope (8 slots).
    static let fmAmpSlotKeys   = ["attack", "decay", "sustain", "release",
                                  "modAttack", "modDecay", "modSustain", "modRelease"]
    static let fmAmpSlotLabels = ["ATK", "DEC", "SUS", "REL",
                                  "M ATK", "M DEC", "M SUS", "M REL"]
    static let fmModADSR   = ["modAttack", "modDecay", "modSustain", "modRelease"]
    static let fmAmpADSR   = ["attack", "decay", "sustain", "release"]
    static let fmMatrixSrc = ["ENV", "WOB", "GHOST", "VEL"]
    static let fmMatrixDst = ["RATIO", "DEPTH", "FDBK", "M LVL"]

    // v9 Phase 2b: every engine/type is now encoder-driven (SoundView fully retired).
    func soundEncoderDriven(_ t: Int) -> Bool { true }
    /// True when track `t` is a melodic GRAN track playing the QUANTA voice.
    func granQuanta(_ t: Int) -> Bool { t >= 0 && t < AppState.trackCount && trackEngine[t] == 3 && trackTypes[t] != "texture" && granVoice[t] == 1 }
    static let quantaTextureLabels = ["POS", "TIME", "SPRAY", "DENS", "GRAIN", "SHIFT", "CHAOS", "SCATTER"]
    static let quantaShapeLabels = ["LEVEL", "WIDTH", "WINDOW", "FILTER", "VEL>POS", "TOUCH", "DIR", "VOICE"]
    /// Real-unit readouts of the QUANTA controls (mirrors `pushGranular`).
    private func quantaReadout(_ slot: Int, page: String, _ t: Int) -> (name: String, value: String) {
        func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }
        if page == "TEXTURE" {
            switch slot {
            case 0: return ("POS", pct(granScrub[t] * 100))
            case 1: return ("TIME", granReadout("rate", qTime[t]))
            case 2:
                let sp = qSpray[t] / 100
                if sp < 0.02 { return ("SPRAY", "OFF") }
                let sec = 0.003 * pow(2700, sp)
                return ("SPRAY", sec < 1 ? "\(Int((sec * 1000).rounded())) ms" : String(format: "%.1f s", sec))
            case 3:
                let d = qDens[t] / 100
                if d >= 0.92 { return ("DENS", "KEY") }
                if d >= 0.80 { return ("DENS", "→KEY") }
                let hz = 0.4 * pow(600, d / 0.92)
                return ("DENS", hz < 10 ? String(format: "%.1f Hz", hz) : "\(Int(hz.rounded())) Hz")
            case 4:
                let g = qGrain[t] / 100
                if qDens[t] / 100 >= 0.86 { let n = pow(12, g); return ("GRAIN", String(format: "%.1f per", n)) }
                let ms = 4 * pow(125, g)
                return ("GRAIN", ms < 100 ? String(format: "%.0f ms", ms) : "\(Int(ms.rounded())) ms")
            case 5:
                let st = quantaShiftValue(qShift[t])
                return ("SHIFT", st == 0 ? "0" : String(format: "%+.1f st", st).replacingOccurrences(of: ".0 st", with: " st"))
            case 6: return ("CHAOS", pct(qChaos[t]))
            default: return ("SCATTER", AppState.granScatterNames[min(4, max(0, granScatter[t]))])
            }
        }
        let modeNames = ["FWD", "REV", "ALT"]
        switch slot {
        case 0: return ("LEVEL", pct(granMix[t]))
        case 1: return ("WIDTH", pct(granWidth[t]))
        case 2: return ("WINDOW", granReadout("window", granWindow[t]))
        case 3: return ("FILTER", qTone[t] < 1 ? "OPEN" : pct(qTone[t]))
        case 4:
            let v = (qVelPos[t] - 50) / 50 * 100
            return ("VEL>POS", abs(v) < 4 ? "OFF" : String(format: "%+.0f%%", v))
        case 5: return ("TOUCH", pct(qTouch[t]))
        case 6: return ("DIR", modeNames[min(2, max(0, granMode[t]))])
        default: return ("VOICE", "QUANTA")
        }
    }
    /// SHIFT knob → semitones (±24) with a magnet on whole semitones.
    func quantaShiftValue(_ k: Double) -> Double {
        let st = (k - 50) / 50 * 24
        let r = st.rounded()
        return abs(st - r) < 0.12 ? r : st
    }
    var soundPageNames: [String] {
        let t = track
        // Every layout ends with LIB — the shared sound-preset library page.
        if trackTypes[t] == "texture" { return ["TEXTURE", "SHAPE", "SRC", "LFO1", "LFO2", "LFO3", "LIB"] }   // dedicated granular pages
        if trackEngine[t] == 3 { return ["TEXTURE", "SHAPE", "SRC", "ADSR", "SAMPLE", "ARP", "LFO1", "LFO2", "LFO3", "LIB"] }   // granular synth
        if trackEngine[t] == 5 { return ["MIDI", "ARP"] }                            // MIDI OUT: routing + arp (no LIB — sound presets don't apply)
        if droneTrack(t) { return AppState.dronePageNames }                          // DRONE: chord-born drone (no LIB yet)
        if trackTypes[t] == "drum" { return trackHasSample(t) ? ["SAMPLE", "LIB"] : ["DRUM", "LIB"] }
        if trackEngine[t] == 2 {                                                         // sampler engine (an assigned sample alone does not make a track a sampler)
            if SynthEngine.shared.samplerIsNative {                                      // SMPL v2: loop / voice / zones / capture / auto-sample banks
                return ["SAMPLE", "VOICE", "MULTI"] + (samplerWorkflow != nil ? ["CAPTURE", "AUTO"] : []) + ["ARP", "LIB"]
            }
            return ["SAMPLE", "ARP", "LIB"]
        }
        if trackEngine[t] == 4 { return ["OPS", "FILT", "MOD", "ADSR", "MATRIX", "MX2", "ARP", "LFO1", "LFO2", "LFO3", "LIB"] }
        if trackEngine[t] == 1 { return ["WT", "OSC", "FILT", "ADSR", "ARP", "LFO1", "LFO2", "LFO3", "LIB"] }   // table selector leads
        return ["OSC", "FILT", "ADSR", "ARP", "LFO1", "LFO2", "LFO3", "LIB"]
    }
    /// Real-unit granular readout (mirrors pushGranular / the old granKnob sub-label).
    private func granReadout(_ key: String, _ v: Double) -> String {
        switch key {
        case "grainSize": return "\(Int((5 + v / 100 * 495).rounded()))ms"
        case "density":   return "\(Int((10 + v / 100 * 990).rounded()))Hz"
        case "pitchRand": return String(format: "±%.1f", v / 100 * 12)
        case "attack":    return String(format: "%.2fs", v / 100 * 2)
        case "release":   return String(format: "%.2fs", v / 100 * 4)
        case "jitter", "width", "filter", "feedback", "spray": return "\(Int(v))%"
        case "rate":
            let r = (v - 50) / 50 * 2
            return abs(r) < 0.05 ? "FREEZE" : String(format: "%+.2f×", r)
        case "window":
            switch v {
            case ..<20:  return "SWELL"
            case ..<45:  return "SOFT"
            case ...55:  return "HANN"
            case ..<80:  return "SHARP"
            default:     return "PERC"
            }
        default:          return String(format: "%.2f", v / 100)
        }
    }
    /// v12 wavetable MOTION readout: bipolar scan travel around centre-off.
    private func wtMotionReadout(_ v: Double) -> String {
        let m = Int(((v - 50) / 50 * 100).rounded())
        return abs(m) < 4 ? "OFF" : String(format: "%+d%%", m)
    }
    /// v12 wavetable M RATE readout (mirrors the 0.05…8 Hz mapping in applyWavetable).
    private func wtRateReadout(_ v: Double, voice: Int) -> String {
        let r = wtMotionRatio(v, voice: voice)
        if r > 0 { return r == r.rounded() ? String(format: "×%.0f", r) : String(format: "×%.1f", r) }
        let hz = wtMotionHz(v, voice: voice)
        return hz < 1 ? String(format: "%.2fHz", hz) : String(format: "%.1fHz", hz)
    }
    /// M RATE → Hz. CLASSIC: the whole knob, 0.05…8 Hz. New voice: the lower three quarters (same curve, same range), the
    /// top quarter is audio-rate scanning at a ratio of the note's pitch (`wtMotionRatio`).
    func wtMotionHz(_ knob: Double, voice: Int) -> Double {
        voice == 1 ? 0.05 * pow(160.0, min(knob, 75) / 75) : 0.05 * pow(160.0, knob / 100)
    }
    func wtMotionRatio(_ knob: Double, voice: Int) -> Double {
        guard voice == 1, knob > 75 else { return 0 }
        let r = WaveVoice.trackRatios
        return r[Int(min(0.999, (knob - 75) / 25) * Double(r.count))]
    }
    func wtMotionKnob(forHz hz: Double, voice: Int) -> Double {
        let x = log(max(0.05, min(8, hz)) / 0.05) / log(160.0)
        return voice == 1 ? x * 75 : x * 100
    }
    func soundPage() -> String { soundPageNames[min(page, soundPageNames.count - 1)] }
    private func lfoIndexForPage(_ pg: String) -> Int { (Int(pg.dropFirst(3)) ?? 1) - 1 }

    private func tableIndexValue(_ t: Int, _ osc: Int) -> Double {
        let lib = wavetableLibrary; guard lib.count > 1 else { return 0 }
        let cur = lib.firstIndex { $0.id == oscWavetable[t][osc] } ?? 0
        return Double(cur) / Double(lib.count - 1) * 100
    }

    /// Modulation/MAP target id for the SOUND group's slot i (nil = not a modulatable knob).
    func soundParamId(_ i: Int) -> String? {
        if droneTrack(track) { return nil }          // DRONE knobs are not LFO targets (yet)
        guard soundEncoderDriven(track) else {
            return i < 8 ? "sound-\(track)-osc\(i < 4 ? 1 : 2)-\(AppState.soundKeys[i % 4])" : nil
        }
        let t = track
        switch soundPage() {
        case "OSC":  return "sound-\(t)-osc\(i < 4 ? 1 : 2)-\(AppState.soundKeys[i % 4])"
        case "ADSR":
            if trackEngine[t] == 4 { return i < 8 ? "fm-\(t)-\(AppState.fmAmpSlotKeys[i])" : nil }
            return "sound-\(t)-osc\(i < 4 ? 1 : 2)-\(AppState.soundADSR[i % 4])"
        case "WT":
            switch i {
            case 3: return "sound-\(t)-osc1-scan"
            case 4: return "sound-\(t)-osc2-scan"
            case 5: return "sound-\(t)-wt-unison"
            case 6: return "sound-\(t)-wt-motion"
            case 7: return "sound-\(t)-wt-mrate"
            default: return nil
            }
        case "GRAIN": return i < 6 ? "grainer-\(t)-\(AppState.granKeys[i])" : nil
        case "TEXTURE":
            if granQuanta(t) {
                let q: [String?] = [nil, "grainer-\(t)-qTime", "grainer-\(t)-qSpray", "grainer-\(t)-qDens", "grainer-\(t)-qGrain",
                                    "grainer-\(t)-qShift", "grainer-\(t)-qChaos", nil]
                return i < 8 ? q[i] : nil
            }
            let ids: [String?] = ["grainer-\(t)-grainSize", "grainer-\(t)-density", "grainer-\(t)-spray",
                                  "grainer-\(t)-jitter", "grainer-\(t)-pitchRand", nil,
                                  "grainer-\(t)-rate", "grainer-\(t)-feedback"]
            return i < 8 ? ids[i] : nil
        case "SHAPE":
            if granQuanta(t) {
                let q: [String?] = ["grainer-\(t)-mix", "grainer-\(t)-width", "grainer-\(t)-window", "grainer-\(t)-qTone",
                                    "grainer-\(t)-qVelPos", "grainer-\(t)-qTouch", nil, nil]
                return i < 8 ? q[i] : nil
            }
            let ids: [String?] = ["grainer-\(t)-mix", "grainer-\(t)-width", "grainer-\(t)-window",
                                  "grainer-\(t)-filter", nil, nil, nil, nil]
            return i < 8 ? ids[i] : nil
        case "DRUM": let pad = selectedSamplePad[t]
                     return i < 4 ? "sound-\(t)-drum\(pad)-\(AppState.drumKeys[i])" : nil
        case "OPS":
            return i < 8 ? "fm-\(t)-\(AppState.fmOpsSlotKeys[i])" : nil
        case "FILT":
            if trackEngine[t] == 4 {
                // slot 3 = VOICE (PRISM / CLASSIC): filter trio on row 0-1, the mk3 voice quartet on rows 2-3
                let ids: [String?] = ["fm-\(t)-cutoff", "fm-\(t)-fres", "fm-\(t)-fenv", "fm-\(t)-voice",
                                      "fm-\(t)-width", "fm-\(t)-ktrack", "fm-\(t)-offset", "fm-\(t)-growl"]
                return i < 8 ? ids[i] : nil
            }
            if trackEngine[t] == 0 && (i == 4 || i == 5) {
                return i == 4 ? "sound-\(t)-filt-drive" : "sound-\(t)-filt-detune"
            }
            if trackEngine[t] == 1 && (i == 4 || i == 6) {
                return i == 4 ? "sound-\(t)-wt-scanenv" : "sound-\(t)-wt-char"
            }
            return i < 4 ? ["sound-\(t)-filt-env", "sound-\(t)-filt-dec",
                            "sound-\(t)-filt-velf", "sound-\(t)-filt-vela"][i] : nil
        case "ARP":
            // MODE/RATE/RANGE are structural; the generative row is LFO/MAP-modulatable.
            return (i >= 3 && i < 8) ? ["arp-\(t)-gate", "arp-\(t)-pulse", "arp-\(t)-chance",
                                        "arp-\(t)-accent", "arp-\(t)-spice"][i - 3] : nil
        case "MOD":   // 6 slots (knobs 7-8 are blank) — the panel asks for all 8, so bound by the table
            return i < AppState.fmModSlotKeys.count ? "fm-\(t)-\(AppState.fmModSlotKeys[i])" : nil
        case "MATRIX":
            return i < 8 ? "fm-\(t)-mx-\(i / 4)-\(i % 4)" : nil
        case "MX2":
            return i < 8 ? "fm-\(t)-mx-\(2 + i / 4)-\(i % 4)" : nil
        case "SRC":  return nil                      // source routing / freeze / capture aren't modulatable
        case "LIB":  return nil                      // library actions aren't modulatable
        default:     return nil
        }
    }

    // ---- LIVE granular source (SOUND ▸ SRC page) ----
    /// Encoder option list for a track's granular source: the sample, then every other track.
    func granSourceOptions(_ t: Int) -> [Int] {
        [0] + (1...AppState.trackCount).filter { $0 - 1 != t }
    }
    func granSourceLabel(_ t: Int) -> String {
        let s = granSource[t]
        return (s == 0 || s - 1 == t) ? "SMPL" : "TRK \(s)"
    }
    private var granCaptureArm = [Bool](repeating: true, count: AppState.trackCount)

    /// CAPTURE: copy the live ring (ideally frozen) into the sample library as a real sample —
    /// the machine keeps what it just heard. Assignable anywhere: pads, sampler, more granular.
    func captureLiveToLibrary(_ t: Int) {
        let buf = SynthEngine.shared.captureLive(track: t)
        guard buf.count >= 4800 else { showOverlay("CAPTURE", "NOTHING YET"); return }
        let n = (sampleLibrary.compactMap { s -> Int? in
            s.name.hasPrefix("LIVE ") ? Int(s.name.dropFirst(5)) : nil
        }.max() ?? 0) + 1
        let name = "LIVE \(n)"
        sampleLibrary.append(Sample(name: name, sampleRate: SynthEngine.shared.currentSampleRate,
                                    buffer: buf))
        showOverlay("CAPTURED", name)
    }

    func soundValue(_ i: Int) -> Double {
        let t = track
        if let v = droneValue(i) { return v }
        if let v = samplerValue(i) { return v }
        guard soundEncoderDriven(t) else {            // legacy osc path (overlay engines)
            let o = i < 4 ? tracks[t].osc1 : tracks[t].osc2
            let a = [o.waveform, o.octave, o.filter, o.resonance]
            return a[i % 4]
        }
        let o = i < 4 ? tracks[t].osc1 : tracks[t].osc2
        switch soundPage() {
        case "OSC":  return [o.waveform, o.octave, o.filter, o.resonance][i % 4]
        case "ADSR":
            if trackEngine[t] == 4 {
                guard i < 8 else { return 0 }
                let fp = fmParams[t]
                let vals = [fp.attack, fp.decay, fp.sustain, fp.release,
                            fp.modAttack, fp.modDecay, fp.modSustain, fp.modRelease]
                return vals[i]
            }
            return [o.attack, o.decay, o.sustain, o.release][i % 4]
        case "WT":
            switch i {
            case 0: return tableIndexValue(t, 0)
            case 1: return tableIndexValue(t, 1)
            case 2: return oscMorph[t] * 100
            case 3: return oscScanPos[t][0] * 100
            case 4: return oscScanPos[t][1] * 100
            case 5: return oscUnison[t]
            case 6: return oscWtMotion[t]
            case 7: return oscWtMotionRate[t]
            default: return 0
            }
        case "GRAIN":
            let grans = [granGrainSize[t], granDensity[t], granJitter[t], granWidth[t], granFeedback[t], granPitchRand[t]]
            switch i {
            case 0, 1, 2, 3, 4, 5: return grans[i]
            case 6: return Double(min(2, max(0, granMode[t]))) / 2 * 100
            case 7: return granReverse[t] ? 100 : 0
            default: return 0
            }
        case "TEXTURE":
            if granQuanta(t) {
                switch i {
                case 0: return granScrub[t] * 100
                case 1: return qTime[t]
                case 2: return qSpray[t]
                case 3: return qDens[t]
                case 4: return qGrain[t]
                case 5: return qShift[t]
                case 6: return qChaos[t]
                case 7: return Double(min(4, max(0, granScatter[t]))) / 4 * 100
                default: return 0
                }
            }
            switch i {
            case 0: return granGrainSize[t]
            case 1: return granDensity[t]
            case 2: return granSpray[t]
            case 3: return granJitter[t]
            case 4: return granPitchRand[t]
            case 5: return Double(min(4, max(0, granScatter[t]))) / 4 * 100
            case 6: return granRate[t]
            case 7: return granFeedback[t]
            default: return 0
            }
        case "SHAPE":
            if granQuanta(t) {
                switch i {
                case 0: return granMix[t]
                case 1: return granWidth[t]
                case 2: return granWindow[t]
                case 3: return qTone[t]
                case 4: return qVelPos[t]
                case 5: return qTouch[t]
                case 6: return Double(min(2, max(0, granMode[t]))) / 2 * 100
                default: return 100
                }
            }
            switch i {
            case 0: return granMix[t]
            case 1: return granWidth[t]
            case 2: return granWindow[t]
            case 3: return granFilter[t]
            case 4: return isTexture(t) ? granAttack[t] : 0
            case 5: return isTexture(t) ? granRelease[t] : 0
            case 6: return Double(min(2, max(0, granMode[t]))) / 2 * 100
            case 7: return isTexture(t) ? Double(texAutoTarget[t]) / Double(AppState.texAutoTargets.count - 1) * 100 : 0
            default: return 0
            }
        case "SRC":
            switch i {
            case 0:
                let opts = granSourceOptions(t)
                let idx = opts.firstIndex(of: granSource[t]) ?? 0
                return Double(idx) / Double(max(1, opts.count - 1)) * 100
            case 1: return granFrozen[t] ? 100 : 0
            case 2: return 0
            default: return 0
            }
        case "SAMPLE":
            guard let s = editingSample(t) else { return 0 }
            let n = Double(max(1, s.frameCount))
            switch i {
            case 0: return Double(s.startFrame) / n * 100
            case 1: return Double(s.endFrame) / n * 100
            case 2: return min(100, s.gain / 2 * 100)
            case 3: return Double(s.rootMidi - 24) / 72 * 100
            default: return 0
            }
        case "DRUM":
            let r = drumParams[t][selectedSamplePad[t]]
            switch i {
            case 0: return r.pitch
            case 1: return r.decay
            case 2: return r.punch
            case 3: return r.noise
            default: return 0
            }
        case "OPS":
            guard i < 8 else { return 0 }
            let fp = fmParams[t]
            let vals = [fp.fmToneEff, fp.ratio, fp.algoEff, fp.colorEff,
                        fp.feedback, fp.outMixEff, fp.detune, fp.haunt]
            return vals[i]
        case "FILT":
            if trackEngine[t] == 4 {
                let fp = fmParams[t]
                switch i {
                case 0: return fp.filterCutoff ?? 100
                case 1: return fp.filterRes ?? 0
                case 2: return fp.filterEnvAmt ?? 0
                case 3: return fp.voiceEff
                case 4: return fp.widthEff
                case 5: return fp.ktrackEff
                case 6: return fp.offsetEff
                case 7: return fp.growlEff
                default: return 0
                }
            }
            switch i {
            case 0: return filtEnvAmt[t]
            case 1: return filtEnvDec[t]
            case 2: return velFilt[t]
            case 3: return velAmp[t]
            case 4 where trackEngine[t] == 0: return subDrive[t]
            case 5 where trackEngine[t] == 0: return subDetune[t]
            case 7 where trackEngine[t] == 0: return subVoice[t] == 1 ? 100 : 0
            case 4 where trackEngine[t] == 1: return wvScanEnv[t]
            case 5 where trackEngine[t] == 1: return wvVelScan[t]
            case 6 where trackEngine[t] == 1: return wvCharacter[t]
            case 7 where trackEngine[t] == 1: return wtVoice[t] == 1 ? 100 : 0
            default: return 0
            }
        case "ARP":
            switch i {
            case 0: return Double(arpMode[t]) / Double(AppState.arpModeNames.count - 1) * 100
            case 1: return Double(arpRate[t]) / Double(AppState.arpRateNames.count - 1) * 100
            case 2: return Double(arpRange[t] - 1) / 3 * 100
            case 3: return arpGate[t]
            case 4: return arpPulse[t]
            case 5: return arpChance[t]
            case 6: return arpAccent[t]
            case 7: return arpSpice[t]
            default: return 0
            }
        case "MOD":
            guard i < AppState.fmModSlotKeys.count else { return 0 }
            let fp = fmParams[t]
            let vals = [fp.modAttack, fp.modDecay, fp.modSustain, fp.modRelease,
                        fp.carrierLevel, fp.modLevel, fp.strikeEff, fp.touchEff]
            return vals[i]
        case "MATRIX":
            let row = i / 4, col = i % 4
            return fmParams[t].matrix[row][col]
        case "MX2":
            let row = 2 + i / 4, col = i % 4
            return fmParams[t].matrix[row][col]
        case "LIB":
            guard i == 0, soundPresets.count > 1 else { return 0 }
            return Double(min(presetCursor, soundPresets.count - 1))
                 / Double(soundPresets.count - 1) * 100
        case "MIDI":
            switch i {
            case 0: return Double(midiOutChannel[t]) / 15 * 100
            case 1:
                let n = MIDIEngine.shared.destinationCount
                return n > 0 ? Double(min(midiOutDest[t], n)) / Double(n) * 100 : 0
            case 2: return Double(midiOutTranspose[t] + 24) / 48 * 100
            case 3: return Double(midiOutVel[t]) / 127 * 100
            case 4: return Double(midiOutProgram[t] + 1) / 128 * 100
            default: return 0
            }
        default:                                      // LFO1/2/3
            let l = synthLFOs[t][lfoIndexForPage(soundPage())]
            switch i {
            case 0: return l.rate
            case 1: return l.depth
            case 2: return Double(l.waveform) / Double(lfoWaveNames.count - 1) * 100
            case 3: return l.synced ? 100 : 0
            case 4: return Double(l.syncDiv) / Double(syncDivisions.count - 1) * 100
            case 5: return lfoMapArmed(lfoIndexForPage(soundPage())) ? 100 : 0
            default: return 0
            }
        }
    }

    private func lfoMapArmed(_ idx: Int) -> Bool {
        guard let m = mappingLfo else { return false }
        return m.bank == "synth" && m.track == track && m.idx == idx
    }

    func soundReadout(_ i: Int) -> (name: String, value: String) {
        let t = track
        if let r = droneReadout(i) { return r }
        if let r = samplerReadout(i) { return r }
        let waves = ["SAW", "SQR", "TRI", "SIN"]
        func pct(_ v: Double) -> String { "\(Int(v))%" }
        guard soundEncoderDriven(t) else {            // legacy osc readout (overlay engines)
            let o = i < 4 ? tracks[t].osc1 : tracks[t].osc2
            let n = i < 4 ? "1" : "2"
            switch i % 4 {
            case 0: return ("OSC\(n) WAVE", waves[min(3, Int(o.waveform / 26))])
            case 1: let v = Int(o.octave / 20) - 2; return ("OSC\(n) OCT", v > 0 ? "+\(v)" : "\(v)")
            case 2: return ("OSC\(n) CUT", pct(o.filter))
            default: return ("OSC\(n) RES", pct(o.resonance))
            }
        }
        let o = i < 4 ? tracks[t].osc1 : tracks[t].osc2
        let n = i < 4 ? "1" : "2"
        switch soundPage() {
        case "OSC":
            switch i % 4 {
            case 0: return ("OSC\(n) WAVE", waves[min(3, Int(o.waveform / 26))])
            case 1: let v = Int(o.octave / 20) - 2; return ("OSC\(n) OCT", v > 0 ? "+\(v)" : "\(v)")
            case 2: return ("OSC\(n) CUT", pct(o.filter))
            default: return ("OSC\(n) RES", pct(o.resonance))
            }
        case "ADSR":
            if trackEngine[t] == 4 {
                guard i < 8 else { return ("—", "") }
                let fp = fmParams[t]
                let vals = [fp.attack, fp.decay, fp.sustain, fp.release,
                            fp.modAttack, fp.modDecay, fp.modSustain, fp.modRelease]
                return (AppState.fmAmpSlotLabels[i], pct(vals[i]))
            }
            return (["OSC\(n) ATK", "OSC\(n) DEC", "OSC\(n) SUS", "OSC\(n) REL"][i % 4],
                    pct([o.attack, o.decay, o.sustain, o.release][i % 4]))
        case "WT":
            switch i {
            case 0: return ("TABLE 1", wavetable(oscWavetable[t][0])?.name ?? "—")
            case 1: return ("TABLE 2", wavetable(oscWavetable[t][1])?.name ?? "—")
            case 2: return ("MORPH", pct(oscMorph[t] * 100))
            case 3: return ("SCAN 1", pct(oscScanPos[t][0] * 100))
            case 4: return ("SCAN 2", pct(oscScanPos[t][1] * 100))
            case 5: return ("UNISON", oscUnison[t] < 2 ? "OFF" : "\(Int(oscUnison[t]))%")
            case 6: return ("MOTION", wtMotionReadout(oscWtMotion[t]))
            case 7: return ("M RATE", wtRateReadout(oscWtMotionRate[t], voice: wtVoice[t]))
            default: return ("—", "")
            }
        case "GRAIN":
            let modeNames = ["FWD", "REV", "ALT"]
            switch i {
            case 0, 1, 2, 3, 4, 5: return (AppState.granLabels[i], granReadout(AppState.granKeys[i], soundValue(i)))
            case 6: return ("MODE", modeNames[min(2, max(0, granMode[t]))])
            case 7: return ("REV", granReverse[t] ? "ON" : "OFF")
            default: return ("—", "")
            }
        case "TEXTURE":
            if granQuanta(t) { return quantaReadout(i, page: "TEXTURE", t) }
            switch i {
            case 0: return ("GRAIN", granReadout("grainSize", granGrainSize[t]))
            case 1: return ("DENS", granReadout("density", granDensity[t]))
            case 2: return ("SPRAY", pct(granSpray[t]))
            case 3: return ("JITTER", pct(granJitter[t]))
            case 4: return ("PITCH", granReadout("pitchRand", granPitchRand[t]))
            case 5: return ("SCATTER", AppState.granScatterNames[min(4, max(0, granScatter[t]))])
            case 6: return ("RATE", granReadout("rate", granRate[t]))
            case 7: return ("FDBK", pct(granFeedback[t]))
            default: return ("—", "")
            }
        case "SHAPE":
            if granQuanta(t) { return quantaReadout(i, page: "SHAPE", t) }
            let modeNames = ["FWD", "REV", "ALT"]
            switch i {
            case 0: return ("MIX", pct(granMix[t]))
            case 1: return ("WIDTH", pct(granWidth[t]))
            case 2: return ("WINDOW", granReadout("window", granWindow[t]))
            case 3: return ("FILTER", pct(granFilter[t]))
            // texture fade + automation lane are texture-track features; the melodic GRAN
            // synth shapes notes on the ADSR page instead
            case 4: return isTexture(t) ? ("ATTACK", granReadout("attack", granAttack[t])) : ("—", "")
            case 5: return isTexture(t) ? ("RELEASE", granReadout("release", granRelease[t])) : ("—", "")
            case 6: return ("DIR", modeNames[min(2, max(0, granMode[t]))])
            case 7: return isTexture(t) ? ("AUTO TGT", AppState.texAutoTargets[texAutoTarget[t]]) : ("VOICE", "CLASSIC")
            default: return ("—", "")
            }
        case "SRC":
            let live = granSource[t] > 0 && granSource[t] - 1 != t
            switch i {
            case 0: return ("SOURCE", granSourceLabel(t))
            case 1: return live ? ("FREEZE", granFrozen[t] ? "ON" : "OFF") : ("FREEZE", "—")
            case 2: return live ? ("CAPTURE", "TURN ▲") : ("CAPTURE", "—")
            default: return ("—", "")
            }
        case "SAMPLE":
            guard let s = editingSample(t) else { return (i == 0 ? "SAMPLE" : "—", i == 0 ? "NONE" : "") }
            let n = Double(max(1, s.frameCount))
            switch i {
            case 0: return ("START", pct(Double(s.startFrame) / n * 100))
            case 1: return ("END", pct(Double(s.endFrame) / n * 100))
            case 2: return ("GAIN", pct(min(100, s.gain / 2 * 100)))
            case 3: return ("ROOT", Theory.keys[s.rootMidi % 12] + "\(s.rootMidi / 12 - 1)")
            default: return ("—", "")
            }
        case "DRUM":
            let nm = drumNames[selectedSamplePad[t]]
            switch i {
            case 0: return ("\(nm) PIT", pct(drumParams[t][selectedSamplePad[t]].pitch))
            case 1: return ("\(nm) DEC", pct(drumParams[t][selectedSamplePad[t]].decay))
            case 2: return ("\(nm) PUN", pct(drumParams[t][selectedSamplePad[t]].punch))
            case 3: return ("\(nm) NSE", pct(drumParams[t][selectedSamplePad[t]].noise))
            default: return ("—", "")
            }
        case "OPS":
            guard i < 8 else { return ("—", "") }
            let fp = fmParams[t]
            switch i {
            case 0:
                let tv = fp.fmToneEff
                return ("TONE", tv < 2 ? "SINE" : pct(tv))
            case 1: return ("RATIO", FMRatioTable.label(knob0to100: fp.ratio))
            case 2:
                let idx = min(7, max(0, Int((fp.algoEff / 100 * 7).rounded())))
                return ("ALGO", FMAlgo.names[idx])
            case 3:
                let cv = Int(((fp.colorEff - 50) / 50 * 100).rounded())
                return ("COLOR", cv == 0 ? "NEUTRAL" : (cv > 0 ? "+\(cv)" : "\(cv)"))
            case 4: return ("FDBK", pct(fp.feedback))
            case 5: return ("MIX", pct(fp.outMixEff))
            case 6:
                let cents = Int((fp.detune - 50) / 50 * 50)
                return ("DTUN", cents == 0 ? "0¢" : (cents > 0 ? "+\(cents)¢" : "\(cents)¢"))
            default: return ("HAUNT", pct(fp.haunt))
            }
        case "FILT":
            if trackEngine[t] == 4 {
                let fp = fmParams[t]
                switch i {
                case 0:
                    let cut = fp.filterCutoff ?? 100
                    if cut > 99 { return ("CUTOFF", "OPEN") }
                    let hz = 60.0 * pow(16000.0 / 60.0, cut / 100)
                    return ("CUTOFF", hz >= 1000 ? String(format: "%.1fk", hz / 1000) : "\(Int(hz))Hz")
                case 1: return ("RESO", pct(fp.filterRes ?? 0))
                case 2: return ("F.ENV", pct(fp.filterEnvAmt ?? 0))
                case 3: return ("VOICE", fp.prism ? "PRISM" : "CLASSIC")
                case 4: return ("WIDTH", fp.widthEff < 2 ? "MONO" : pct(fp.widthEff))
                case 5: return ("K.TRK", fp.ktrackEff < 2 ? "OFF" : pct(fp.ktrackEff))
                case 6:
                    let hz = (fp.offsetEff - 50) / 50 * 8.0
                    return ("OFFSET", abs(hz) < 0.16 ? "OFF" : String(format: "%+.1fHz", hz))
                case 7: return ("GROWL", fp.growlEff < 2 ? "OFF" : pct(fp.growlEff))
                default: return ("—", "")
                }
            }
            switch i {
            case 0:
                let oct = (filtEnvAmt[t] - 50) / 50 * 5
                return ("ENV", abs(oct) < 0.1 ? "OFF" : String(format: "%+.1f OCT", oct))
            case 1:
                let v = filtEnvDec[t]
                return ("F.DEC", v < 2 ? "=AMP" : String(format: "%.2fs", 0.05 + v / 100 * 3))
            case 2: return ("VEL>FLT", pct(velFilt[t]))
            case 3: return ("VEL>AMP", pct(velAmp[t]))
            case 4 where trackEngine[t] == 0:
                return ("DRIVE", subVoice[t] == 1 ? pct(subDrive[t]) : "—")
            case 5 where trackEngine[t] == 0:
                guard subVoice[t] == 1 else { return ("DETUNE", "—") }
                let c = AnalogVoice.detuneCents(subDetune[t] / 100)
                return ("DETUNE", subDetune[t] < 0.5 ? "OFF" : String(format: c < 10 ? "%.1f¢" : "%.0f¢", c))
            case 7 where trackEngine[t] == 0: return ("VOICE", subVoice[t] == 1 ? "ANALOG" : "CLASSIC")
            case 4 where trackEngine[t] == 1:
                guard wtVoice[t] == 1 else { return ("SCAN ENV", "—") }
                let v = (wvScanEnv[t] - 50) / 50 * 100
                return ("SCAN ENV", abs(v) < 4 ? "OFF" : String(format: "%+.0f%%", v))
            case 5 where trackEngine[t] == 1: return ("VEL>SCAN", wtVoice[t] == 1 ? pct(wvVelScan[t]) : "—")
            case 6 where trackEngine[t] == 1:
                guard wtVoice[t] == 1 else { return ("CHARACT", "—") }
                return ("CHARACT", wvCharacter[t] < 4 ? "LIQUID" : wvCharacter[t] > 96 ? "STEPPED" : pct(wvCharacter[t]))
            case 7 where trackEngine[t] == 1: return ("VOICE", wtVoice[t] == 1 ? WaveVoice.name : "CLASSIC")
            default: return ("—", "")
            }
        case "ARP":
            switch i {
            case 0: return ("MODE", AppState.arpModeNames[min(arpMode[t], AppState.arpModeNames.count - 1)])
            case 1: return ("RATE", AppState.arpRateNames[min(arpRate[t], AppState.arpRateNames.count - 1)])
            case 2: return ("RANGE", "\(arpRange[t]) OCT")
            case 3: return ("GATE", "\(Int((max(0.05, arpGate[t] / 100 * 1.5) * 100).rounded()))%")
            case 4:
                let k = max(1, min(16, Int((arpPulse[t] / 100 * 16).rounded())))
                return ("PULSE", k >= 16 ? "ALL" : "\(k)/16")
            case 5: return ("CHANCE", pct(arpChance[t]))
            case 6: return ("ACCENT", arpAccent[t] < 2 ? "OFF" : pct(arpAccent[t]))
            case 7: return ("SPICE", arpSpice[t] < 2 ? "OFF" : pct(arpSpice[t]))
            default: return ("—", "")
            }
        case "MOD":
            guard i < AppState.fmModSlotKeys.count else { return ("—", "") }
            let fp = fmParams[t]
            let vals = [fp.modAttack, fp.modDecay, fp.modSustain, fp.modRelease,
                        fp.carrierLevel, fp.modLevel, fp.strikeEff, fp.touchEff]
            if i >= 6 && !fp.prism { return (AppState.fmModSlotLabels[i], "—") }       // PRISM-only controls
            return (AppState.fmModSlotLabels[i], pct(vals[i]))
        case "MATRIX", "MX2":
            let row = soundPage() == "MATRIX" ? i / 4 : 2 + i / 4
            let col = i % 4
            return ("\(AppState.fmMatrixSrc[row])→\(AppState.fmMatrixDst[col])",
                    pct(fmParams[t].matrix[row][col]))
        case "LIB":
            switch i {
            case 0: return ("BROWSE", presetAtCursor?.name ?? "EMPTY")
            case 1: return ("LOAD", soundPresets.isEmpty ? "—" : "TURN ▸")
            case 2: return ("SAVE", "TURN ▸")
            case 3: return ("DELETE", soundPresets.isEmpty ? "—" : (shift ? "TURN ▸" : "+SHIFT"))
            default: return ("—", "")
            }
        case "MIDI":
            switch i {
            case 0: return ("CHANNEL", "\(midiOutChannel[t] + 1)")
            case 1: return ("DEST", midiOutDest[t] == 0 ? "ALL"
                                  : MIDIEngine.shared.destinationName(midiOutDest[t] - 1))
            case 2: let v = midiOutTranspose[t]; return ("TRANS", v > 0 ? "+\(v)" : "\(v)")
            case 3: return ("VELO", midiOutVel[t] == 0 ? "PLAYED" : "\(midiOutVel[t])")
            case 4: return ("PROGRAM", midiOutProgram[t] < 0 ? "OFF" : "\(midiOutProgram[t] + 1)")
            default: return ("—", "")
            }
        default:
            let idx = lfoIndexForPage(soundPage())
            let l = synthLFOs[t][idx]
            switch i {
            case 0: return ("RATE", l.synced ? syncDivName(l.syncDiv) : pct(l.rate))
            case 1: return ("DEPTH", pct(l.depth))
            case 2: return ("WAVE", lfoWaveNames[min(lfoWaveNames.count - 1, l.waveform)])
            case 3: return ("SYNC", l.synced ? "ON" : "OFF")
            case 4: return ("DIV", syncDivName(l.syncDiv))
            case 5: return ("MAP", lfoMapArmed(idx) ? "ARM" :
                        (l.targetId.isEmpty ? "—" : String(l.targetId.split(separator: "-").suffix(2).joined(separator: " ").uppercased())))
            default: return ("—", "")
            }
        }
    }

    func applySoundEncoder(_ i: Int, _ nb: Double) {
        let t = track
        if droneApply(i, nb) { return }
        if samplerApply(i, nb) { return }
        // MAP arming: while an LFO is armed, turning any modulatable SOUND knob assigns it as target.
        if mappingLfo != nil, let pid = soundParamId(i) { assignTarget(pid); return }
        guard soundEncoderDriven(t) else {            // legacy osc path
            setSynth(track: t, osc: i < 4 ? 0 : 1, key: AppState.soundKeys[i % 4], value: nb); return
        }
        let osc = i < 4 ? 0 : 1
        switch soundPage() {
        case "OSC":
            setSynthFull(track: t, osc: osc, key: AppState.soundKeys[i % 4], value: nb)
            soundEncOverlay(i % 4 == 0 ? "OSC\(osc + 1) WAVE" : "OSC\(osc + 1) \(AppState.soundKeys[i % 4].uppercased())", nb, wave: i % 4 == 0)
        case "ADSR":
            if trackEngine[t] == 4 {
                guard i < 8 else { break }
                setFMParam(t, AppState.fmAmpSlotKeys[i], nb)
                showOverlay(AppState.fmAmpSlotLabels[i], "\(Int(nb))%")
            } else {
                setSynthFull(track: t, osc: osc, key: AppState.soundADSR[i % 4], value: nb)
                showOverlay("OSC\(osc + 1) \(AppState.soundADSR[i % 4].uppercased())", "\(Int(nb))%")
            }
        case "WT":
            switch i {
            case 0: setTableByIndex(t, 0, nb)
            case 1: setTableByIndex(t, 1, nb)
            case 2: oscMorph[t] = min(1, max(0, nb / 100)); pushMorph(); showOverlay("MORPH", "\(Int(nb))%")
            case 3: oscScanPos[t][0] = min(1, max(0, nb / 100)); objectWillChange.send(); pushTrackWave(t); showOverlay("SCAN 1", "\(Int(nb))%")
            case 4: oscScanPos[t][1] = min(1, max(0, nb / 100)); objectWillChange.send(); pushTrackWave(t); showOverlay("SCAN 2", "\(Int(nb))%")
            case 5: oscUnison[t] = min(100, max(0, nb)); objectWillChange.send(); pushTrackWave(t)
                    showOverlay("UNISON", oscUnison[t] < 2 ? "OFF" : "\(Int(nb))%")
            case 6: oscWtMotion[t] = min(100, max(0, nb)); objectWillChange.send(); pushTrackWave(t)
                    showOverlay("MOTION", wtMotionReadout(oscWtMotion[t]))
            case 7: oscWtMotionRate[t] = min(100, max(0, nb)); objectWillChange.send(); pushTrackWave(t)
                    showOverlay("M RATE", wtRateReadout(oscWtMotionRate[t], voice: wtVoice[t]))
            default: break
            }
        case "GRAIN":
            switch i {
            case 0, 1, 2, 3, 4, 5:
                setGranularParam(t, AppState.granKeys[i], nb)
                showOverlay(AppState.granLabels[i], granReadout(AppState.granKeys[i], nb))
            case 6: granMode[t] = min(2, max(0, Int(nb / 100 * 3))); pushGranular()
                    showOverlay("GRAIN MODE", ["FWD", "REV", "ALT"][granMode[t]])
            case 7: granReverse[t] = nb > 50; pushGranular(); showOverlay("GRAIN REV", granReverse[t] ? "ON" : "OFF")
            default: break
            }
        case "TEXTURE":
            if granQuanta(t) {
                switch i {
                case 0: granScrub[t] = min(1, max(0, nb / 100))
                case 1: qTime[t] = nb
                case 2: qSpray[t] = nb
                case 3: qDens[t] = nb
                case 4: qGrain[t] = nb
                case 5: qShift[t] = nb
                case 6: qChaos[t] = nb
                default: granScatter[t] = min(4, max(0, Int(nb / 100 * 5)))
                }
                objectWillChange.send(); pushGranular()
                let r = quantaReadout(i, page: "TEXTURE", t); showOverlay(r.name, r.value)
                break
            }
            switch i {
            case 0: setGranularParam(t, "grainSize", nb); showOverlay("GRAIN", granReadout("grainSize", nb))
            case 1: setGranularParam(t, "density", nb);   showOverlay("DENS",  granReadout("density", nb))
            case 2: setGranularParam(t, "spray", nb);     showOverlay("SPRAY", "\(Int(nb))%")
            case 3: setGranularParam(t, "jitter", nb);    showOverlay("JITTER", "\(Int(nb))%")
            case 4: setGranularParam(t, "pitchRand", nb); showOverlay("PITCH", granReadout("pitchRand", nb))
            case 5: granScatter[t] = min(4, max(0, Int(nb / 100 * 5))); pushGranular()
                    showOverlay("SCATTER", AppState.granScatterNames[granScatter[t]])
            case 6: setGranularParam(t, "rate", nb);      showOverlay("RATE", granReadout("rate", nb))
            case 7: setGranularParam(t, "feedback", nb);  showOverlay("FDBK",  "\(Int(nb))%")
            default: break
            }
        case "SHAPE":
            if !isTexture(t) && trackEngine[t] == 3 && i == 7 {   // VOICE switch (QUANTA / CLASSIC), either voice's layout
                let v = nb >= 50 ? 1 : 0
                if v != granVoice[t] {
                    granVoice[t] = v
                    granSourceKey[t] = ""                       // force the source handoff for the new voice
                    objectWillChange.send(); pushGranularBuffer(t); pushGranular()
                }
                showOverlay("VOICE", v == 1 ? "QUANTA" : "CLASSIC")
                break
            }
            if granQuanta(t) {
                switch i {
                case 0: granMix[t] = nb
                case 1: granWidth[t] = nb
                case 2: granWindow[t] = nb
                case 3: qTone[t] = nb
                case 4: qVelPos[t] = nb
                case 5: qTouch[t] = nb
                default: granMode[t] = min(2, max(0, Int(nb / 100 * 3)))
                }
                objectWillChange.send(); pushGranular()
                let r = quantaReadout(i, page: "SHAPE", t); showOverlay(r.name, r.value)
                break
            }
            switch i {
            case 0: setGranularParam(t, "mix", nb);     showOverlay("MIX", "\(Int(nb))%")
            case 1: setGranularParam(t, "width", nb);   showOverlay("WIDTH", "\(Int(nb))%")
            case 2: setGranularParam(t, "window", nb);  showOverlay("WINDOW", granReadout("window", nb))
            case 3: setGranularParam(t, "filter", nb);  showOverlay("FILTER", "\(Int(nb))%")
            case 4: guard isTexture(t) else { break }
                    setGranularParam(t, "attack", nb);  showOverlay("ATTACK", granReadout("attack", nb))
            case 5: guard isTexture(t) else { break }
                    setGranularParam(t, "release", nb); showOverlay("RELEASE", granReadout("release", nb))
            case 6: granMode[t] = min(2, max(0, Int(nb / 100 * 3))); pushGranular()
                    showOverlay("DIR", ["FWD", "REV", "ALT"][granMode[t]])
            case 7: guard isTexture(t) else { break }
                    texAutoTarget[t] = min(AppState.texAutoTargets.count - 1, max(0, Int(nb / 100 * Double(AppState.texAutoTargets.count))))
                    objectWillChange.send(); showOverlay("AUTO TGT", AppState.texAutoTargets[texAutoTarget[t]])
            default: break
            }
        case "SRC":
            switch i {
            case 0:
                let opts = granSourceOptions(t)
                let idx = min(opts.count - 1, max(0, Int(nb / 100 * Double(opts.count))))
                if granSource[t] != opts[idx] {
                    granSource[t] = opts[idx]
                    if granSource[t] == 0 { granFrozen[t] = false }   // freeze is a live-ring notion
                    // QUANTA on a rolling LIVE ring: TIME at its centre detent holds the moment (the grains then repeat at the key);
                    // at natural speed the ring just plays through (the source's own pitch), so a fresh live source starts held
                    if granQuanta(t) && granSource[t] > 0 && abs(qTime[t] - 75) < 1 { qTime[t] = 50 }
                    objectWillChange.send(); pushGranular()
                }
                showOverlay("SOURCE", granSourceLabel(t))
            case 1:
                guard granSource[t] > 0 && granSource[t] - 1 != t else { break }
                let on = nb > 50
                if granFrozen[t] != on {
                    granFrozen[t] = on
                    objectWillChange.send(); pushGranular()
                    showOverlay("FREEZE", on ? "● HELD" : "ROLLING")
                }
            case 2:
                guard granSource[t] > 0 && granSource[t] - 1 != t else { break }
                // action encoder: crossing the top fires one capture; wind back down to re-arm
                if nb > 60 && granCaptureArm[t] {
                    granCaptureArm[t] = false
                    captureLiveToLibrary(t)
                } else if nb < 40 {
                    granCaptureArm[t] = true
                }
            default: break
            }
        case "SAMPLE":
            updateEditingSample(t) { s in
                switch i {
                case 0: s.startFrame = max(0, min(Int(nb / 100 * Double(s.frameCount)), s.endFrame - 1))
                case 1: s.endFrame = max(s.startFrame + 1, min(Int(nb / 100 * Double(s.frameCount)), s.frameCount))
                case 2: s.gain = nb / 100 * 2
                case 3: s.rootMidi = 24 + Int((nb / 100 * 72).rounded())
                default: break
                }
            }
            if i < 4 { showOverlay(["START", "END", "GAIN", "ROOT"][i], "\(Int(nb))%") }
        case "DRUM":
            if i < 4 { let pad = selectedSamplePad[t]
                setDrumParam(track: t, pad: pad, key: AppState.drumKeys[i], value: nb)
                showOverlay("\(drumNames[pad]) \(AppState.drumKeys[i].uppercased())", "\(Int(nb))%") }
        case "OPS":
            guard i < 8 else { break }
            setFMParam(t, AppState.fmOpsSlotKeys[i], nb, snapRatio: i == 1)
            showOverlay(AppState.fmOpsSlotLabels[i], soundReadout(i).value)
        case "FILT":
            if trackEngine[t] == 4 {
                let keys: [String?] = ["cutoff", "fres", "fenv", "voice",
                                       "width", "ktrack", "offset", "growl"]
                guard i < 8, let key = keys[i] else { break }
                setFMParam(t, key, key == "voice" ? (nb >= 50 ? 100 : 0) : nb)
                showOverlay(soundReadout(i).name, soundReadout(i).value)
                break
            }
            if trackEngine[t] == 1 && i >= 4 {
                let fv = min(100, max(0, nb))
                switch i {
                case 4: wvScanEnv[t] = fv
                case 5: wvVelScan[t] = fv
                case 6: wvCharacter[t] = fv
                default:
                    let v = fv >= 50 ? 1 : 0
                    if v != wtVoice[t] {
                        // M RATE keeps its rate across the switch: the new voice gives the top quarter of the knob to
                        // audio-rate (note-tracked) scanning, so the same Hz sits at a different knob position.
                        let hz = wtMotionHz(oscWtMotionRate[t], voice: wtVoice[t])
                        wtVoice[t] = v
                        oscWtMotionRate[t] = wtMotionKnob(forHz: hz, voice: v)
                    }
                }
                objectWillChange.send()
                pushTrackWave(t)
                showOverlay(soundReadout(i).name, soundReadout(i).value)
                break
            }
            if trackEngine[t] == 0 && (i == 4 || i == 5 || i == 7) {
                let fv = min(100, max(0, nb))
                switch i {
                case 4: subDrive[t] = fv
                case 5: subDetune[t] = fv
                default:
                    let v = fv >= 50 ? 1 : 0
                    if v != subVoice[t] {
                        // Keep both filters where they were: the two voices map CUT differently (classic is
                        // linear in Hz with no key tracking; analog is exponential, calibrated at C3).
                        for o in 0..<2 {
                            var p = o == 0 ? tracks[t].osc1 : tracks[t].osc2
                            p.filter = 100 * (v == 1 ? AnalogVoice.analogCutoff(fromClassic: p.filter / 100)
                                                     : AnalogVoice.classicCutoff(fromAnalog: p.filter / 100))
                            if o == 0 { tracks[t].osc1 = p } else { tracks[t].osc2 = p }
                        }
                        subVoice[t] = v
                        pushTrackFilter(t)
                    }
                }
                objectWillChange.send()
                showOverlay(soundReadout(i).name, soundReadout(i).value)
                break
            }
            guard i < 4 else { break }
            let fv = min(100, max(0, nb))
            switch i {
            case 0: filtEnvAmt[t] = fv
            case 1: filtEnvDec[t] = fv
            case 2: velFilt[t] = fv
            default: velAmp[t] = fv
            }
            objectWillChange.send()
            showOverlay(soundReadout(i).name, soundReadout(i).value)
        case "ARP":
            guard i < 8 else { break }
            let av = min(100, max(0, nb))
            switch i {
            case 0:
                let m = Int((av / 100 * Double(AppState.arpModeNames.count - 1)).rounded())
                if m != arpMode[t] {
                    arpMode[t] = m
                    if m == 0 { arpClear(t) }         // OFF empties the pool immediately
                }
            case 1: arpRate[t] = Int((av / 100 * Double(AppState.arpRateNames.count - 1)).rounded())
            case 2: arpRange[t] = 1 + Int((av / 100 * 3).rounded())
            case 3: arpGate[t] = av
            case 4: arpPulse[t] = av
            case 5: arpChance[t] = av
            case 6: arpAccent[t] = av
            default: arpSpice[t] = av
            }
            objectWillChange.send()
            showOverlay(soundReadout(i).name, soundReadout(i).value)
        case "MOD":
            guard i < AppState.fmModSlotKeys.count else { break }
            setFMParam(t, AppState.fmModSlotKeys[i], nb)
            showOverlay(AppState.fmModSlotLabels[i], "\(Int(nb))%")
        case "MATRIX":
            setFMMatrix(t, row: i / 4, col: i % 4, nb)
            showOverlay(soundReadout(i).name, "\(Int(nb))%")
        case "MX2":
            setFMMatrix(t, row: 2 + i / 4, col: i % 4, nb)
            showOverlay(soundReadout(i).name, "\(Int(nb))%")
        case "LIB":
            loadSoundPresetsIfNeeded()
            switch i {
            case 0:
                guard soundPresets.count > 0 else { break }
                let idx = min(soundPresets.count - 1,
                              max(0, Int((nb / 100 * Double(max(1, soundPresets.count - 1))).rounded())))
                if idx != presetCursor {
                    presetCursor = idx
                    showOverlay("SOUND", soundPresets[idx].name)
                }
            case 1: libAction(1, nb) { if let p = self.presetAtCursor { self.loadSoundPreset(p) } }
            case 2: libAction(2, nb) { self.saveCurrentSoundPreset() }
            case 3:
                if shift { libAction(3, nb) { self.deleteSoundPresetAtCursor() } }
                else if nb > 55 { showOverlay("DELETE", "HOLD SHIFT + TURN") }
            default: break
            }
        case "MIDI":
            switch i {
            case 0:
                let ch = min(15, max(0, Int(nb / 100 * 16)))
                if ch != midiOutChannel[t] { midiPanic(t); midiOutChannel[t] = ch }
                showOverlay("MIDI CH", "\(ch + 1)")
            case 1:
                let n = MIDIEngine.shared.destinationCount
                let d = min(n, max(0, Int(nb / 100 * Double(n + 1))))
                if d != midiOutDest[t] { midiPanic(t); midiOutDest[t] = d }
                showOverlay("DEST", d == 0 ? "ALL" : MIDIEngine.shared.destinationName(d - 1))
            case 2:
                midiOutTranspose[t] = min(24, max(-24, Int((nb / 100 * 48 - 24).rounded())))
                let v = midiOutTranspose[t]
                showOverlay("TRANS", v > 0 ? "+\(v)" : "\(v)")
            case 3:
                midiOutVel[t] = min(127, max(0, Int((nb / 100 * 127).rounded())))
                showOverlay("VELO", midiOutVel[t] == 0 ? "AS PLAYED" : "\(midiOutVel[t])")
            case 4:
                let p = min(127, max(-1, Int((nb / 100 * 129 - 1).rounded())))
                if p != midiOutProgram[t] {
                    midiOutProgram[t] = p
                    if p >= 0 { MIDIEngine.shared.programChange(p, channel: midiOutChannel[t], dest: midiOutDest[t]) }
                }
                showOverlay("PROGRAM", p < 0 ? "OFF" : "\(p + 1)")
            default: break
            }
        default:                                      // LFO1/2/3
            let idx = lfoIndexForPage(soundPage())
            switch i {
            case 0: synthLFOs[t][idx].rate = nb; showOverlay("LFO\(idx + 1) RATE", "\(Int(nb))%")
            case 1: synthLFOs[t][idx].depth = nb; showOverlay("LFO\(idx + 1) DEPTH", "\(Int(nb))%")
            case 2: synthLFOs[t][idx].waveform = min(lfoWaveNames.count - 1, Int(nb / 100 * Double(lfoWaveNames.count)))
                    showOverlay("LFO\(idx + 1) WAVE", lfoWaveNames[synthLFOs[t][idx].waveform])
            case 3: synthLFOs[t][idx].synced = nb > 50; showOverlay("LFO\(idx + 1) SYNC", nb > 50 ? "ON" : "OFF")
            case 4: synthLFOs[t][idx].syncDiv = min(syncDivisions.count - 1, Int(nb / 100 * Double(syncDivisions.count)))
                    showOverlay("LFO\(idx + 1) DIV", syncDivName(synthLFOs[t][idx].syncDiv))
            case 5: if (nb > 50) != lfoMapArmed(idx) { setMappingLfo(t, idx, "synth") }
            default: break
            }
        }
    }

    private func soundEncOverlay(_ label: String, _ nb: Double, wave: Bool) {
        if wave { showOverlay(label, ["SAW", "SQR", "TRI", "SIN"][Int(nb / 26) % 4]) }
        else { showOverlay(label, "\(Int(nb))%") }
    }

    private func setTableByIndex(_ t: Int, _ osc: Int, _ nb: Double) {
        let lib = wavetableLibrary; guard !lib.isEmpty else { return }
        let idx = min(lib.count - 1, max(0, Int((nb / 100 * Double(lib.count - 1)).rounded())))
        oscWavetable[t][osc] = lib[idx].id
        if trackEngine[t] != 1 { setTrackEngine(t, 1) }
        objectWillChange.send()
        showOverlay("TABLE \(osc + 1)", lib[idx].name)
    }

    // ---- v9 FX group (paged encoders; always encoder-driven) ----
    // Pages: SLOT 1…6 (TYPE · MODE · ≤5 params · TONE) then FX LFO 1…6. Slot select rides `page`.
    // MARK: - FX page

    func fxToneSupported(_ type: String) -> Bool {
        ["delay", "reverb", "distortion", "bit-crusher"].contains(type)
    }
    // ---- delay family (TAPE ECHO … GRANULAR): up to 12 params = two banks of six on encoders 2…7 (no SYNC/TONE encoders; SYNC = long-press / SHIFT-turn on TIME) ----
    /// True for the six new delay modes (ids tape2 … gran2); the old PING-PONG / SLAPBACK v1 / MULTI-TAP v1 keep their TIME·FBACK·x·MIX page.
    func fxFamilyMode(_ s: FXSlotConfig) -> Bool {
        let id = fxMode(s.type, s.mode)?.id ?? ""
        return (s.type == "delay" && dlFamilyCode(id) >= 0) || (s.type == "distortion" && dsFamilyCode(id) >= 0)      // up to 12 params in two banks of six
    }
    /// Index of the first parameter shown on encoders 2…7 of this slot's page (bank B starts at 6).
    func fxBankBase(_ s: FXSlotConfig) -> Int {
        guard fxFamilyMode(s) else { return 0 }
        let n = fxParams(s.type, s.mode).count
        return n > 6 ? min(1, fxBank) * 6 : 0
    }
    func fxHasBankB(_ s: FXSlotConfig) -> Bool { fxFamilyMode(s) && fxParams(s.type, s.mode).count > 6 }
    /// The parameter key an encoder slot (2…7) addresses on this slot, nil when unused.
    func fxKey(_ s: FXSlotConfig, _ i: Int) -> String? {
        let prm = fxParams(s.type, s.mode)
        if fxFamilyMode(s) {
            guard i >= 2 && i <= 7 else { return nil }
            let k = fxBankBase(s) + i - 2
            return k < prm.count ? prm[k] : nil
        }
        guard i >= 2 && i <= 6, i - 2 < prm.count else { return nil }
        return prm[i - 2]
    }
    /// Readout name + text for a delay-family parameter (musician's units).
    func fxFamilyReadout(_ s: FXSlotConfig, _ key: String) -> (String, String) {
        let mode = fxMode(s.type, s.mode)?.id ?? ""
        let v = key == "TIME" && s.synced ? (s.params["TIME"] ?? knobFromSyncDiv(s.syncDiv)) : (s.params[key] ?? 0)
        if s.type == "distortion" { return (key, dsValueLabel(mode: mode, key: key, value: v, sr: SynthEngine.shared.currentSampleRate) ?? "\(Int(v))%") }
        if let lab = dlValueLabel(mode: mode, key: key, value: v, synced: s.synced, bpm: bpm) { return (key, lab) }
        return (key, "\(Int(v))%")
    }
    var fxPageCount: Int { 12 }                        // 6 slots + 6 FX LFOs
    private func fxLfoIndex() -> Int? { page >= 6 ? page - 6 : nil }
    private func fxSlot() -> Int { min(page, 5) }

    /// True when encoder slot `i` is the delay TIME param (first slot param).
    private func fxIsDelayTimeKnob(_ i: Int) -> Bool {
        guard fxLfoIndex() == nil else { return false }
        let s = fxChains[track][fxSlot()]
        guard s.type == "delay" else { return false }
        let prm = fxParams(s.type, s.mode)
        return i == 2 && !prm.isEmpty && prm[0] == "TIME" && (!fxFamilyMode(s) || fxBankBase(s) == 0)
    }

    func fxParamId(_ i: Int) -> String? {
        guard fxLfoIndex() == nil else { return nil }
        let t = track, slot = fxSlot()
        let prm = fxParams(fxChains[t][slot].type, fxChains[t][slot].mode)
        if fxFamilyMode(fxChains[t][slot]) {
            if let k = fxKey(fxChains[t][slot], i) { return "fx-\(t)-\(slot)-\(k)" }
            return nil
        }
        if i >= 2 && i <= 6, i - 2 < prm.count { return "fx-\(t)-\(slot)-\(prm[i - 2])" }
        if i == 7, fxToneSupported(fxChains[t][slot].type) { return "fx-\(t)-\(slot)-tone" }
        return nil
    }

    func fxValue(_ i: Int) -> Double {
        let t = track
        if let idx = fxLfoIndex() {
            let l = fxLFOs[t][idx]
            switch i {
            case 0: return l.rate
            case 1: return l.depth
            case 2: return Double(l.waveform) / Double(lfoWaveNames.count - 1) * 100
            case 3: return l.synced ? 100 : 0
            case 4: return Double(l.syncDiv) / Double(syncDivisions.count - 1) * 100
            case 5: return (mappingLfo.map { $0.bank == "fx" && $0.track == t && $0.idx == idx } ?? false) ? 100 : 0
            default: return 0
            }
        }
        let slot = fxSlot(); let s = fxChains[t][slot]
        switch i {
        case 0: let ix = fxTypes.firstIndex { $0.id == s.type } ?? 0
                return Double(ix) / Double(fxTypes.count - 1) * 100
        case 1: guard let ty = fxType(s.type), !ty.modes.isEmpty else { return 0 }
                let mi = ty.modes.firstIndex { $0.id == s.mode } ?? 0
                return ty.modes.count > 1 ? Double(mi) / Double(ty.modes.count - 1) * 100 : 0
        case 2...7 where fxFamilyMode(s):
            guard let key = fxKey(s, i) else { return 0 }
            if key == "TIME" && s.synced { return knobFromSyncDiv(s.syncDiv) }
            return s.params[key] ?? 0
        case 2, 3, 4, 5, 6:
            if s.type == "delay" && i == 6 {
                return s.synced ? 100 : 0
            }
            let prm = fxParams(s.type, s.mode); let pi = i - 2
            guard pi < prm.count else { return 0 }
            if s.type == "delay" && prm[pi] == "TIME" && s.synced {
                return knobFromSyncDiv(s.syncDiv)
            }
            return s.params[prm[pi]] ?? 0
        default: return fxToneSupported(s.type) ? s.tone : 0
        }
    }

    func fxReadout(_ i: Int) -> (name: String, value: String) {
        let t = track
        func pct(_ v: Double) -> String { "\(Int(v))%" }
        if let idx = fxLfoIndex() {
            let l = fxLFOs[t][idx]
            switch i {
            case 0: return ("RATE", l.synced ? syncDivName(l.syncDiv) : pct(l.rate))
            case 1: return ("DEPTH", pct(l.depth))
            case 2: return ("WAVE", lfoWaveNames[min(lfoWaveNames.count - 1, l.waveform)])
            case 3: return ("SYNC", l.synced ? "ON" : "OFF")
            case 4: return ("DIV", syncDivName(l.syncDiv))
            case 5: return ("MAP", (mappingLfo.map { $0.bank == "fx" && $0.track == t && $0.idx == idx } ?? false) ? "ARM" :
                        (l.targetId.isEmpty ? "—" : String(l.targetId.split(separator: "-").suffix(2).joined(separator: " ").uppercased())))
            default: return ("—", "")
            }
        }
        let slot = fxSlot(); let s = fxChains[t][slot]
        switch i {
        case 0: return ("TYPE", fxType(s.type)?.label ?? "—")
        case 1: return ("MODE", fxMode(s.type, s.mode)?.label ?? "—")
        case 2...7 where fxFamilyMode(s):
            guard let key = fxKey(s, i) else { return ("—", "") }
            return fxFamilyReadout(s, key)
        case 2, 3, 4, 5, 6:
            if s.type == "delay" && i == 6 {
                return ("SYNC", s.synced ? "ON" : "OFF")
            }
            let prm = fxParams(s.type, s.mode); let pi = i - 2
            guard pi < prm.count else { return ("—", "") }
            let key = prm[pi]
            if s.type == "delay" && key == "TIME" {
                let mode = fxMode(s.type, s.mode)?.id ?? ""
                if s.synced {
                    let div = syncDivFromKnob(s.params["TIME"] ?? knobFromSyncDiv(s.syncDiv))
                    return ("TIME", delaySyncTimeLabel(divIdx: div, bpm: bpm))
                }
                return ("TIME", delayFreeTimeLabel(mode: mode, knob0to100: s.params["TIME"] ?? 50))
            }
            if s.type == "reverb", let lab = rvValueLabel(mode: s.mode, key: key, value: s.params[key] ?? 0) { return (key, lab) }
            return (key, pct(s.params[key] ?? 0))
        default: return fxToneSupported(s.type) ? ("TONE", pct(s.tone)) : ("—", "")
        }
    }

    /// Long-press on the delay TIME knob toggles Sync/Free (display-zone SYNC button does the same).
    func fxKnobLongPress(_ i: Int) {
        guard mode == .FX, fxIsDelayTimeKnob(i) else { return }
        toggleFxSync(fxSlot())
    }

    func applyFxEncoder(_ i: Int, _ nb: Double) {
        let t = track
        // MAP arming: while an FX LFO is armed, turning a slot param encoder assigns it as target.
        if mappingLfo != nil, let pid = fxParamId(i) { assignTarget(pid); return }
        if let idx = fxLfoIndex() {
            switch i {
            case 0: fxLFOs[t][idx].rate = nb; pushFX(); showOverlay("FX LFO\(idx + 1) RATE", "\(Int(nb))%")
            case 1: fxLFOs[t][idx].depth = nb; pushFX(); showOverlay("FX LFO\(idx + 1) DEPTH", "\(Int(nb))%")
            case 2: fxLFOs[t][idx].waveform = min(lfoWaveNames.count - 1, Int(nb / 100 * Double(lfoWaveNames.count)))
                    pushFX(); showOverlay("FX LFO\(idx + 1) WAVE", lfoWaveNames[fxLFOs[t][idx].waveform])
            case 3: fxLFOs[t][idx].synced = nb > 50; pushFX(); showOverlay("FX LFO\(idx + 1) SYNC", nb > 50 ? "ON" : "OFF")
            case 4: fxLFOs[t][idx].syncDiv = min(syncDivisions.count - 1, Int(nb / 100 * Double(syncDivisions.count)))
                    pushFX(); showOverlay("FX LFO\(idx + 1) DIV", syncDivName(fxLFOs[t][idx].syncDiv))
            case 5: let armed = (mappingLfo.map { $0.bank == "fx" && $0.track == t && $0.idx == idx } ?? false)
                    if (nb > 50) != armed { setMappingLfo(t, idx, "fx") }
            default: break
            }
            return
        }
        let slot = fxSlot(); let s = fxChains[t][slot]
        switch i {
        case 0:
            let ix = min(fxTypes.count - 1, max(0, Int((nb / 100 * Double(fxTypes.count - 1)).rounded())))
            if fxTypes[ix].id != s.type { changeFxType(slot, fxTypes[ix].id) }
        case 1:
            guard let ty = fxType(s.type), !ty.modes.isEmpty else { return }
            let mi = min(ty.modes.count - 1, max(0, Int((nb / 100 * Double(ty.modes.count - 1)).rounded())))
            if ty.modes[mi].id != s.mode { setFxModeIndex(slot, mi) }
        case 2...7 where fxFamilyMode(s):
            guard let key = fxKey(s, i) else { break }
            let mode = fxMode(s.type, s.mode)?.id ?? ""
            if shift && key == "TIME" { toggleFxSync(slot); return }
            if key == "TIME" && s.synced {
                let div = syncDivFromKnob(nb)
                fxChains[t][slot].syncDiv = div
                setFxParam(slot, "TIME", knobFromSyncDiv(div))
                showOverlay("TIME", dlTimeLabel(mode: mode, knob: knobFromSyncDiv(div), synced: true, bpm: bpm))
            } else {
                setFxParam(slot, key, nb)
                showOverlay(key, (s.type == "distortion" ? dsValueLabel(mode: mode, key: key, value: nb, sr: SynthEngine.shared.currentSampleRate) : dlValueLabel(mode: mode, key: key, value: nb, synced: s.synced, bpm: bpm)) ?? "\(Int(nb))%")
            }
        case 2, 3, 4, 5, 6:
            if s.type == "delay" && i == 6 {
                let syncOn = nb > 50
                if syncOn != s.synced {
                    toggleFxSync(slot)
                }
                return
            }
            let prm = fxParams(s.type, s.mode); let pi = i - 2
            guard pi < prm.count else { break }
            let key = prm[pi]
            if shift && s.type == "delay" && key == "TIME" {
                toggleFxSync(slot)
                return
            }
            if s.type == "delay" && key == "TIME" && s.synced {
                let div = syncDivFromKnob(nb)
                let snapped = knobFromSyncDiv(div)
                fxChains[t][slot].syncDiv = div
                setFxParam(slot, "TIME", snapped)
                showOverlay("DELAY SYNC", delaySyncTimeLabel(divIdx: div, bpm: bpm))
            } else {
                setFxParam(slot, key, nb)
                if s.type == "delay" && key == "TIME" {
                    let mode = fxMode(s.type, s.mode)?.id ?? ""
                    showOverlay("TIME", delayFreeTimeLabel(mode: mode, knob0to100: nb))
                } else if s.type == "reverb", let lab = rvValueLabel(mode: s.mode, key: key, value: nb) {
                    showOverlay(key, lab)
                } else {
                    showOverlay(key, "\(Int(nb))%")
                }
            }
        default:
            if fxToneSupported(s.type) { setFxTone(slot, nb); showOverlay("TONE", "\(Int(nb))%") }
        }
    }

    /// Set a slot's mode by index (mirrors cycleFxMode's param reseed).
    func setFxModeIndex(_ slot: Int, _ idx: Int) {
        guard let type = fxType(fxChains[track][slot].type), idx < type.modes.count else { return }
        let next = type.modes[idx]
        let carriedMix = fxChains[track][slot].params["MIX"]
        var params: [String: Double] = [:]
        for p in next.params { params[p] = (p == "MIX" ? carriedMix : nil) ?? fxParamDefault(mode: next.id, key: p) }
        fxChains[track][slot].mode = next.id
        fxChains[track][slot].params = params
        pushFX()
        showOverlay("FX MODE", next.label)
    }

    // ---- v9 MIX group (paged encoders; the 8 encoders map to the 8 TRACKS) ----
    static let mixPageNames = ["LEVELS", "PAN", "MUTE/SOLO"]
    // MARK: - MIX page

    private func mixPage() -> String { AppState.mixPageNames[min(page, AppState.mixPageNames.count - 1)] }
    private func panLabel(_ v: Double) -> String {
        if abs(v - 50) < 1 { return "C" }
        return v < 50 ? "L\(Int((50 - v) / 50 * 99))" : "R\(Int((v - 50) / 50 * 99))"
    }

    // The eight MIX encoders address the eight tracks of the current track page (`trackForSelector`): tracks 1–8 on page 1, 9–16 on page 2.
    func mixValue(_ e: Int) -> Double {
        let i = trackForSelector(e)
        switch mixPage() {
        case "LEVELS": return vol[i]
        case "PAN":    return pan[i]
        default:       return soloed[i] ? 100 : (muted[i] ? 55 : 0)
        }
    }
    func mixReadout(_ e: Int) -> (name: String, value: String) {
        let i = trackForSelector(e)
        switch mixPage() {
        case "LEVELS": return ("T\(i + 1) VOL", "\(Int(vol[i]))%")
        case "PAN":    return ("T\(i + 1) PAN", panLabel(pan[i]))
        default:       return ("TRK \(i + 1)", soloed[i] ? "SOLO" : (muted[i] ? "MUTE" : "—"))
        }
    }
    func applyMixEncoder(_ e: Int, _ nb: Double) {
        let i = trackForSelector(e)
        // MAP arming: with an LFO armed, turning a LEVELS/PAN encoder assigns it as target
        // (this used to live on the display's touch sliders — the display is no longer touched).
        if mappingLfo != nil, let pid = encoderParamId(e) { assignTarget(pid); return }
        switch mixPage() {
        case "LEVELS": setVol(i, nb); showOverlay("T\(i + 1) VOL", "\(Int(nb))%")
        case "PAN":    setPan(i, nb); showOverlay("T\(i + 1) PAN", panLabel(nb))
        default:                                          // MUTE/SOLO: 3-state per track
            if nb < 33 { muted[i] = false; soloed[i] = false; showOverlay("TRK \(i + 1)", "ON") }
            else if nb < 66 { muted[i] = true; soloed[i] = false; showOverlay("TRK \(i + 1)", "MUTE") }
            else { soloed[i] = true; muted[i] = false; showOverlay("TRK \(i + 1)", "SOLO") }
            pushGains()
        }
    }

    // ---- v9 PTRN group (display panel; enc0 selects the active pattern) ----
    // MARK: - PTRN / Scale encoders

    func ptrnValue(_ i: Int) -> Double { i == 0 ? Double(activePattern) / 15 * 100 : 0 }
    func applyPtrnEncoder(_ i: Int, _ nb: Double) {
        guard i == 0 else { return }
        let p = min(15, max(0, Int((nb / 100 * 15).rounded())))
        if p != activePattern { selectPattern(p) }
    }

    // ---- v9 SCALE group (single encoder page: ROOT · SCALE) ----
    static let scaleOrder = ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"]
    func scaleValue(_ i: Int) -> Double {
        switch i {
        case 0: return Double(root) / 11 * 100
        case 1: return Double(AppState.scaleOrder.firstIndex(of: scale) ?? 0) / Double(AppState.scaleOrder.count - 1) * 100
        default: return 0
        }
    }
    func applyScaleEncoder(_ i: Int, _ nb: Double) {
        switch i {
        case 0: let k = min(11, max(0, Int((nb / 100 * 11).rounded()))); root = k; showOverlay("ROOT", Theory.keys[k])
        case 1: let ix = min(AppState.scaleOrder.count - 1, max(0, Int((nb / 100 * Double(AppState.scaleOrder.count - 1)).rounded())))
                scale = AppState.scaleOrder[ix]; showOverlay("SCALE", Theory.scaleNames[scale] ?? scale)
        default: break
        }
    }

    func resetEncoderToDefault(_ i: Int) {
        let t = track
        
        // If we are holding a step, it acts on step parameters
        if heldStep != nil {
            switch i {
            case 0: applyStepEncoder(i, 70.0) // Step velocity default is 0.7 (70%)
            case 1: applyStepEncoder(i, 50.0) // Step octave default is 0 offset (50% dial)
            case 4, 5: applyStepEncoder(i, 0.0) // COND → TRACK / LEN → AUTO (chord LEN is enc 4)
            default: break
            }
            return
        }
        
        switch mode {
        case .ENGINE:
            switch i {
            case 1: applyEngineEncoder(i, 0.0)      // Subtractive engine
            case 2: applyEngineEncoder(i, 0.0)      // Chromatic off
            case 3: applyEngineEncoder(i, 0.0)      // Follow off
            case 4: applyEngineEncoder(i, 0.0)      // Strum off (hold)
            default: break
            }
            
        case .SOUND:
            if droneReset(i) { return }
            if samplerReset(i) { return }
            switch soundPage() {
            case "OSC":
                if i < 4 {
                    let vals = [0.0, 50.0, 65.0, 20.0]
                    applySoundEncoder(i, vals[i % 4])
                } else {
                    let vals = [30.0, 50.0, 50.0, 25.0]
                    applySoundEncoder(i, vals[i % 4])
                }
            case "ADSR":
                if trackEngine[t] == 4 {
                    let vals = [3.0, 42.0, 72.0, 38.0, 3.0, 38.0, 0.0, 28.0]
                    if i < vals.count { applySoundEncoder(i, vals[i]) }
                } else {
                    let vals = [8.0, 55.0, 45.0, 40.0]
                    applySoundEncoder(i, vals[i % 4])
                }
            case "FILT":
                if trackEngine[t] == 4 {
                    switch i {
                    case 0: applySoundEncoder(i, 100.0) // Cutoff: wide open (bypass)
                    case 1, 2: applySoundEncoder(i, 0.0) // Res / env amount: off
                    default: break
                    }
                } else {
                    switch i {
                    case 0: applySoundEncoder(i, subVoice[t] == 1 ? 25.0 : 17.0)   // ENV: −2.5 oct (analog) / legacy −3.3 oct
                    case 1, 2: applySoundEncoder(i, 0.0) // F.DEC =AMP / VEL>FLT off
                    case 3: applySoundEncoder(i, 100.0)  // VEL>AMP: full
                    case 4: applySoundEncoder(i, trackEngine[t] == 1 ? 50.0 : 40.0)   // DRIVE: clean but alive / WAVE: SCAN ENV off
                    case 5: applySoundEncoder(i, trackEngine[t] == 1 ? 40.0 : 45.0)   // DETUNE: ≈ 5 ¢ / WAVE: VEL>SCAN 40
                    case 6: if trackEngine[t] == 1 { applySoundEncoder(i, 0.0) }        // WAVE: CHARACTER liquid
                    case 7: applySoundEncoder(i, 100.0)  // VOICE: ANALOG / FLOW
                    default: break
                    }
                }
            case "ARP":
                switch i {
                case 0: applySoundEncoder(i, 0.0)        // MODE: off
                case 1: applySoundEncoder(i, 60.0)       // RATE: 1/16
                case 2: applySoundEncoder(i, 0.0)        // RANGE: 1 oct
                case 3: applySoundEncoder(i, 55.0)       // GATE
                case 4, 5: applySoundEncoder(i, 100.0)   // PULSE all / CHANCE certain
                case 6, 7: applySoundEncoder(i, 0.0)     // ACCENT / SPICE off
                default: break
                }
            case "WT":
                switch i {
                case 2: applySoundEncoder(i, 50.0)  // Morph: even mix (50%)
                case 3, 4: applySoundEncoder(i, 0.0) // Scans: 0
                case 5: applySoundEncoder(i, 25.0)  // Unison: subtle default spread
                case 6: applySoundEncoder(i, 50.0)  // Motion: centre = off
                case 7: applySoundEncoder(i, 35.0)  // M Rate: ~0.3 Hz
                default: break
                }
            case "GRAIN":
                switch i {
                case 0: applySoundEncoder(i, 23.0)  // Size: 23
                case 1: applySoundEncoder(i, 31.0)  // Density: 31
                case 2, 3, 4, 5, 6, 7: applySoundEncoder(i, 0.0)
                default: break
                }
            case "TEXTURE" where granQuanta(t):
                let d: [Double] = [0, 75, 0, 96, 30, 50, 0, 0]
                if i < 8 { applySoundEncoder(i, d[i]) }
            case "SHAPE" where granQuanta(t):
                let d: [Double] = [100, 0, 50, 0, 50, 40, 0]
                if i < 7 { applySoundEncoder(i, d[i]) }
            case "TEXTURE":
                switch i {
                case 0: applySoundEncoder(i, 23.0)
                case 1: applySoundEncoder(i, 31.0)
                case 6: applySoundEncoder(i, 50.0)  // RATE: centre = frozen playhead
                case 2, 3, 4, 5, 7: applySoundEncoder(i, 0.0)
                default: break
                }
            case "SHAPE":
                switch i {
                case 0: applySoundEncoder(i, 100.0) // MIX: full wet
                case 2: applySoundEncoder(i, 50.0)  // WINDOW: centre = Hann
                case 4: applySoundEncoder(i, 6.0)   // ATTACK default
                case 5: applySoundEncoder(i, 30.0)  // RELEASE default
                default: applySoundEncoder(i, 0.0)
                }
            case "SAMPLE":
                switch i {
                case 0: applySoundEncoder(i, 0.0)   // start: 0
                case 1: applySoundEncoder(i, 100.0) // end: 100
                case 2: applySoundEncoder(i, 50.0)  // gain: 50 (linear 1.0)
                case 3: applySoundEncoder(i, 50.0)  // root: 50 (MIDI 60)
                default: break
                }
            case "DRUM":
                if i < 4 { applySoundEncoder(i, 50.0) } // pitch, decay, punch, noise: 50
            case "OPS":
                let vals = [FMRatioTable.knobIndex(for: 1.0), 32.0, 0.0, 78.0, 52.0, 50.0, 0.0, 3.0]
                if i < vals.count { applySoundEncoder(i, vals[i]) }
            case "MOD":
                let vals = [3.0, 38.0, 0.0, 28.0, 3.0, 42.0, 72.0, 38.0]
                if i < vals.count { applySoundEncoder(i, vals[i]) }
            case "MATRIX", "MX2":
                applySoundEncoder(i, 0.0)
            case "LIB": break                        // no reset semantics on the library page
            default: // LFO1/2/3
                switch i {
                case 0: applySoundEncoder(i, 50.0)  // rate: 50
                case 1: applySoundEncoder(i, 0.0)   // depth: 0
                case 2: applySoundEncoder(i, 0.0)   // waveform: sine (0)
                case 3: applySoundEncoder(i, 0.0)   // sync: off (0)
                case 4: applySoundEncoder(i, 25.0)  // syncDiv: default index 2 (DOT 1/4)
                case 5:
                    let idx = lfoIndexForPage(soundPage())
                    synthLFOs[t][idx].targetId = ""
                    mappingLfo = nil
                    showOverlay("LFO\(idx + 1) MAP", "CLEARED")
                default: break
                }
            }
            
        case .FX:
            if let idx = fxLfoIndex() {
                switch i {
                case 0: applyFxEncoder(i, 50.0)    // rate: 50
                case 1: applyFxEncoder(i, 0.0)     // depth: 0
                case 2: applyFxEncoder(i, 0.0)     // waveform: sine (0)
                case 3: applyFxEncoder(i, 0.0)     // sync: off (0)
                case 4: applyFxEncoder(i, 37.5)    // syncDiv: default index 3 (1/4) (index 3 / 8 * 100) -> 37.5
                case 5:
                    fxLFOs[t][idx].targetId = ""
                    mappingLfo = nil
                    pushFX()
                    showOverlay("FX LFO\(idx + 1) MAP", "CLEARED")
                default: break
                }
            } else {
                let slot = fxSlot()
                let s = fxChains[t][slot]
                switch i {
                case 2...7 where fxFamilyMode(s):
                    if let key = fxKey(s, i) {
                        if key == "TIME" && s.synced {
                            fxChains[t][slot].syncDiv = 3
                            applyFxEncoder(i, knobFromSyncDiv(3))
                        } else { applyFxEncoder(i, fxParamDefault(mode: s.mode, key: key)) }
                    }
                case 2, 3, 4, 5, 6:
                    let prm = fxParams(s.type, s.mode)
                    let pi = i - 2
                    if pi < prm.count {
                        let name = prm[pi]
                        if s.type == "delay" && name == "TIME" {
                            if s.synced {
                                fxChains[t][slot].syncDiv = 3
                                applyFxEncoder(i, knobFromSyncDiv(3))
                            } else {
                                applyFxEncoder(i, 50)
                            }
                        } else {
                            applyFxEncoder(i, fxParamDefault(mode: s.mode, key: name))
                        }
                    }
                case 7:
                    if fxToneSupported(s.type) { applyFxEncoder(i, 50.0) } // tone: 50
                default: break
                }
            }
            
        case .MIX:
            switch mixPage() {
            case "LEVELS": applyMixEncoder(i, 75.0) // default level: 75%
            case "PAN":    applyMixEncoder(i, 50.0) // center
            case "MUTE/SOLO": applyMixEncoder(i, 0.0) // active
            default: break
            }
            
        case .SCALE:
            switch i {
            case 0: applyScaleEncoder(i, 0.0)  // Root: C
            case 1: applyScaleEncoder(i, 20.0) // Scale: Minor (index 1 of 5 -> 20.0)
            default: break
            }
            
        case .PTRN:
            if i == 0 { applyPtrnEncoder(i, 0.0) } // pattern: 1
            
        case .none:
            // sequencer default
            let lane = (trackTypes[t] == "drum") ? armedDrumLane : nil
            
            func len(_ nb: Double) {
                let v = Int((nb / 100 * 63).rounded()) + 1
                seqLength[t] = v
                showOverlay("SEQ LENGTH", "\(v) STEPS")
            }
            
            if shift {
                switch i {
                case 0: seqPage[t] = 0; showOverlay("VIEW PAGE", "PAGE 1")
                case 1: seqPlayDir[t] = 0; showOverlay("PLAY DIR", "FWD")
                case 2: seqSwing[t] = 0; showOverlay("SWING", "0%")
                case 3: seqSpread[t] = 0; showOverlay("SPREAD", "0%")
                // 4/5 (euclid) deliberately have no double-tap default — resetting would wipe the lane
                case 6:
                    if driftEra == 1 { driftTether[t] = 3; driftRun[t] = nil; showOverlay("TETHER", GenDrift.tetherNames[3]) }
                    else { seqMutReset[t] = 0; showOverlay("MUT HOME", "OFF") }
                case 7: probTime[t] = 0; showOverlay("HUMAN", "0%")
                default: break
                }
            } else if let l = lane {
                let nm = drumNames[l + drumSeqBank[t] * 8]
                switch i {
                case 0: len(23.8)
                case 1: drumProb[t][l + drumSeqBank[t] * 8].trig = 0; showOverlay("\(nm) TRIG", "0%")
                case 2: drumProb[t][l + drumSeqBank[t] * 8].velocity = 0; showOverlay("\(nm) VEL", "0%")
                case 3: drumProb[t][l + drumSeqBank[t] * 8].octave = 0; showOverlay("\(nm) OCT", "0%")
                case 4: drumProb[t][l + drumSeqBank[t] * 8].note = 0; showOverlay("\(nm) NOTE", "OFF")
                case 5: drumProb[t][l + drumSeqBank[t] * 8].ratchet = 0; showOverlay("\(nm) RATCH", "0%")
                case 6: drumProb[t][l + drumSeqBank[t] * 8].condition = 0; showOverlay("\(nm) COND", "EVERY")
                default: drumProb[t][l + drumSeqBank[t] * 8].mutation = 0; showOverlay("\(nm) \(driftEra == 1 ? "DRIFT" : "MUT")", "0%")
                }
            } else {
                switch i {
                case 0: len(23.8)
                case 1: probTrig[t] = 0; showOverlay("TRIG PROB", "0%")
                case 2: probVelocity[t] = 0; showOverlay("VEL PROB", "0%")
                case 3: probOctave[t] = 0; showOverlay("OCT PROB", "0%")
                case 4: probNote[t] = 0; showOverlay("NOTE PROB", "OFF")
                case 5: probRatchet[t] = 0; showOverlay("RATCHET", "0%")
                case 6: seqCondition[t] = 0; showOverlay("CONDITION", "EVERY")
                default: seqMutation[t] = 0; showOverlay(driftEra == 1 ? "DRIFT" : "MUTATION", "0%")
                }
            }
        }
    }

    /// Canonical generative name lists — single source for readouts, overlays and step p-locks.
    static let stepCondNames = ["EVERY", "2ND", "3RD", "4TH", "1:2", "1:3", "1:4", "1ST", "FILL"]
    static let noteZoneNames = ["OFF", "OCT", "ADJ", "SCALE", "WILD", "CHORD"]
    static let mutResetOpts = [0, 1, 2, 4, 8, 16]

    // MARK: - Encoder display & knob readouts

    func knobReadout(_ i: Int) -> (name: String, value: String) {
        let t = track
        let zones = AppState.noteZoneNames
        let conds = AppState.stepCondNames
        let dirs  = ["FWD", "REV", "PING", "RND", "WALK"]
        func pct(_ v: Int) -> String { "\(v)%" }
        if heldStep != nil { return stepReadout(i) }     // v9 hold-to-edit overrides the group
        switch mode {
        case .SOUND:
            return soundReadout(i)
        case .ENGINE:
            return engineReadout(i)
        case .MIX:
            return mixReadout(i)
        case .SCALE:
            switch i {
            case 0: return ("ROOT", Theory.keys[root])
            case 1: return ("SCALE", scale.uppercased())
            default: return ("—", "")
            }
        case .FX:
            return fxReadout(i)
        case .PTRN:
            return (i == 0 ? "PATTERN" : "—", i == 0 ? "\(activePattern + 1)/16" : "")
        case .none:
            // sequencer default — three sub-layers (SHIFT structural+generative / armed drum
            // lane / base). SHIFT wins first so the display matches what the encoders write.
            if shift {
                switch i {
                case 0: return ("VIEW PAGE", "\(seqPage[t] + 1)")
                case 1: return ("PLAY DIR", dirs[min(4, seqPlayDir[t])])
                case 2: return ("SWING", pct(seqSwing[t]))
                case 3: return ("SPREAD", pct(seqSpread[t]))
                case 4:
                    guard let l = euclidLaneFor(t) else { return ("EUCLID", "—") }
                    let h = euclidHits[t][l]
                    return ("EUCLID", h < 0 ? "OFF" : "\(h) HITS")
                case 5:
                    guard let l = euclidLaneFor(t) else { return ("ROTATE", "—") }
                    return ("ROTATE", "\(euclidRot[t][l])")
                case 6:
                    if driftEra == 1 { return ("TETHER", GenDrift.tetherNames[max(0, min(5, driftTether[t]))]) }
                    let v = seqMutReset[t]
                    return ("MUT HOME", v == 0 ? "OFF" : "\(v) LOOPS")
                default: return ("HUMAN", pct(probTime[t]))
                }
            }
            if trackTypes[t] == "drum", let l = armedDrumLane {
                let d = drumProb[t][l + drumSeqBank[t] * 8]; let nm = drumNames[l + drumSeqBank[t] * 8]
                switch i {
                case 0: return ("LENGTH", "\(seqLength[t]) ST")
                case 1: return ("\(nm) TRIG", pct(d.trig))
                case 2: return ("\(nm) VEL", pct(d.velocity))
                case 3: return ("\(nm) OCT", pct(d.octave))
                case 4: return ("\(nm) NOTE", zones[min(5, d.note)])
                case 5: return ("\(nm) RATCH", pct(d.ratchet))
                case 6: return ("\(nm) COND", conds[min(8, d.condition)])
                default: return ("\(nm) \(driftEra == 1 ? "DRIFT" : "MUT")", pct(d.mutation))
                }
            }
            // Short fixed names so the display cells never rescale (typographic stability).
            switch i {
            case 0: return ("LENGTH", "\(seqLength[t]) ST")
            case 1: return ("TRIG", pct(probTrig[t]))
            case 2: return ("VEL", pct(probVelocity[t]))
            case 3: return ("OCT", pct(probOctave[t]))
            case 4: return ("NOTE", zones[min(5, probNote[t])])
            case 5: return ("RATCH", pct(probRatchet[t]))
            case 6: return ("COND", conds[min(8, seqCondition[t])])
            default: return (driftEra == 1 ? "DRIFT" : "MUT", pct(seqMutation[t]))
            }
        }
    }

    /// Which lane the Euclid encoders address: armed lane on drums, last-played row on melodic.
    private func euclidLaneFor(_ t: Int) -> Int? {
        if trackTypes[t] == "drum" { return armedDrumLane.map { $0 + drumSeqBank[t] * 8 } }
        if trackTypes[t] == "melodic" { return max(0, min(7, lastPlayed[t])) }
        return nil
    }

    /// Normalised 0…100 value for encoder slot i in the CURRENT group/state — the single source
    /// both the knob arcs and the display cells' value bars read, so they can never disagree.
    /// (Moved out of KnobGrid so the display grid shares it.)
    func encoderDisplayValue(_ i: Int) -> Double {
        let t = track
        if heldStep != nil { return stepValue(i) }         // v9 hold-to-edit p-locks
        if mode == .ENGINE { return engineValue(i) }
        if mode == .SOUND { return soundValue(i) }
        if mode == .FX { return fxValue(i) }
        if mode == .MIX { return mixValue(i) }
        if mode == .SCALE { return scaleValue(i) }
        if mode == .PTRN { return ptrnValue(i) }
        // sequencer default (.none) — three sub-layers (base / SHIFT structural / armed drum lane)
        let lane = (trackTypes[t] == "drum") ? armedDrumLane : nil
        if shift {
            switch i {
            case 0: return Double(seqPage[t]) / 7 * 100
            case 1: return Double(seqPlayDir[t]) * 25
            case 2: return Double(seqSwing[t])
            case 3: return Double(seqSpread[t])
            case 4:
                guard let l = euclidLaneFor(t), euclidHits[t][l] >= 0 else { return 0 }
                return Double(euclidHits[t][l]) / Double(max(1, seqLength[t])) * 100
            case 5:
                guard let l = euclidLaneFor(t) else { return 0 }
                return Double(euclidRot[t][l]) / Double(max(1, seqLength[t] - 1)) * 100
            case 6:
                if driftEra == 1 { return Double(max(0, min(5, driftTether[t]))) / 5 * 100 }
                let idx = AppState.mutResetOpts.firstIndex(of: seqMutReset[t]) ?? 0
                return Double(idx) / Double(AppState.mutResetOpts.count - 1) * 100
            default: return Double(probTime[t])
            }
        } else if let l = lane {
            let d = drumProb[t][l + drumSeqBank[t] * 8]
            switch i {
            case 0: return Double(seqLength[t] - 1) / 63 * 100
            case 1: return Double(d.trig)
            case 2: return Double(d.velocity)
            case 3: return Double(d.octave)
            case 4: return Double(d.note) / 5 * 100
            case 5: return Double(d.ratchet)
            case 6: return Double(d.condition) / 8 * 100
            default: return Double(d.mutation)
            }
        } else {
            switch i {
            case 0: return Double(seqLength[t] - 1) / 63 * 100
            case 1: return Double(probTrig[t])
            case 2: return Double(probVelocity[t])
            case 3: return Double(probOctave[t])
            case 4: return Double(probNote[t]) / 5 * 100
            case 5: return Double(probRatchet[t])
            case 6: return Double(seqCondition[t]) / 8 * 100
            default: return Double(seqMutation[t])
            }
        }
    }

    /// Modulation/MAP target id for encoder slot i in the current group (nil = not modulatable).
    /// Shared by the knob mod-rings and the display cells' animated value bars.
    func encoderParamId(_ i: Int) -> String? {
        let t = track
        switch mode {
        case .SOUND: return soundParamId(i)
        case .FX:    return fxParamId(i)
        case .MIX:
            switch mixPage() {
            case "LEVELS": return "sound-\(trackForSelector(i))-volume"
            case "PAN":    return "sound-\(trackForSelector(i))-pan"
            default:       return nil
            }
        case .none: // SEQ mode
            if shift { return nil }
            let lane = (trackTypes[t] == "drum") ? armedDrumLane : nil
            if let l = lane {
                switch i {
                case 1: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-trig"
                case 2: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-vel"
                case 3: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-oct"
                case 4: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-note"
                case 5: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-ratch"
                case 7: return "seq-\(t)-drum-\(l + drumSeqBank[t] * 8)-mut"
                default: return nil
                }
            } else {
                switch i {
                case 1: return "seq-\(t)-trigProb"
                case 2: return "seq-\(t)-velProb"
                case 3: return "seq-\(t)-octProb"
                case 4: return "seq-\(t)-noteProb"
                case 5: return "seq-\(t)-ratchProb"
                case 7: return "seq-\(t)-mutation"
                default: return nil
                }
            }
        default:     return nil
        }
    }

    /// Title + takeover flag for the display's encoder grid. The title names what the eight
    /// encoders currently ARE (group · page · n/m); special input states that silently swap the
    /// cells' meaning (p-lock hold/latch, armed drum lane, SHIFT seq layer) re-title the grid
    /// and set `accent` so the whole block visibly changes state.
    func encoderGridState() -> (title: String, accent: Bool) {
        if let hs = heldStep ?? latchedStep { return ("P-LOCK · STEP \(hs.si + 1)", true) }
        if mode == .none, trackTypes[track] == "drum", let l = armedDrumLane {
            return ("\(drumNames[l + drumSeqBank[track] * 8].uppercased()) LANE", true)
        }
        if mode == .none && shift { return ("SHIFT · SEQ SETUP", true) }
        let pages = pageMax > 0 ? " \(pageCur + 1)/\(pageMax + 1)" : ""
        return ("\(mode.rawValue) · \(currentPageLabel)\(pages)", false)
    }

    // ---- display overlay (knob feedback) ----
    @Published var overlayLabel: String? = nil
    @Published var overlayValue: String = ""
    private var overlayToken = 0

    // ---- encoder-grid feedback (display cells mirror the physical 4×2 encoder block) ----
    @Published var activeEncoder: Int? = nil     // grid slot currently being turned → its cell inverts
    private var activeEncoderToken = 0
    private var lastEncoderTouch = Date.distantPast

    /// Called on every grid-encoder turn (the KnobGrid funnel). Highlights the encoder's display
    /// cell in place and suppresses the text overlay — the readout happens in the cell, hardware-style.
    func markEncoderActive(_ i: Int) {
        activeEncoder = i
        lastEncoderTouch = Date()
        activeEncoderToken += 1
        let tk = activeEncoderToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            if self.activeEncoderToken == tk { self.activeEncoder = nil }
        }
    }

    // ---- clock internals ----
    private var timer: DispatchSourceTimer?
    private var pingDir: [Int] = Array(repeating: 1, count: AppState.trackCount)
    private var lastStepTime = Date()

    var stepMs: Double { 60.0 / Double(bpm) / 4.0 * 1000.0 }

    // ---- sample-accurate transport (v15) ----
    // The render thread owns musical time (SynthEngine.sampleTime counts frames). Each tick fires
    // ~25 ms BEFORE its step boundary and schedules that step's events at the boundary's exact
    // sample position — a main-thread hitch can move the tick inside its lookahead window without
    // moving a single note, and boundaries come from sample arithmetic, so drift is impossible.
    var samplesPerStep: Double { SynthEngine.shared.currentSampleRate * stepMs / 1000.0 }
    private var nextStepSample: Double = 0            // absolute sample time of the next boundary
    // How far ahead of the boundary a tick fires (s). 25 ms left too little room: a busy panel
    // redraw on the main thread could eat it and the step then fired ASAP (≈1 in 40 steps late
    // by 15-25 ms in a dense 8-track stress run). 60 ms absorbs that; the only cost is the first
    // step after PLAY landing 35 ms later.
    private let clockLookahead = 0.060

    /// The absolute sample time current triggers aim at (0 = live/immediate). Set around a step's
    /// synchronous trigger cascade the same way `pendingGateId` rides a pad press.
    private(set) var schedSample: Int64 = 0
    func withSchedule(_ at: Int64, _ body: () -> Void) {
        let prev = schedSample; schedSample = at; body(); schedSample = prev
    }
    /// Base for sub-step offsets: the boundary when sequenced, the audio clock's "now" when live.
    var schedBase: Int64 { schedSample != 0 ? schedSample : SynthEngine.shared.sampleTime() }
    /// `schedBase` pushed `seconds` later — swing, nudge, ratchet and roll offsets in samples.
    func schedOffset(_ seconds: Double) -> Int64 {
        schedBase + Int64(seconds * SynthEngine.shared.currentSampleRate)
    }
    /// Wall-clock shim for node-based paths (AudioKit sampler, granular gates) that can't take a
    /// sample time: fire as close to the scheduled boundary as the main thread allows. Deferred
    /// bodies die with the transport, mirroring flushScheduled() for the sample queue.
    func atScheduledWallTime(_ body: @escaping () -> Void) {
        guard schedSample > 0 else { body(); return }
        let delay = Double(schedSample - SynthEngine.shared.sampleTime())
                  / SynthEngine.shared.currentSampleRate
        if delay > 0.002 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.playing else { return }
                body()
            }
        } else {
            body()
        }
    }

    func adjustOctave(_ t: Int, _ delta: Int) {
        padOctave[t] = max(-4, min(4, padOctave[t] + delta))
        let o = padOctave[t]
        showOverlay("TRK \(t + 1) OCT", o > 0 ? "+\(o)" : "\(o)")
    }

    func showOverlay(_ label: String, _ value: String) {
        // Grid-encoder turns read out in their inverted display cell; the overlay is reserved for
        // events that have no cell (transport, octave keys, pattern ops, the master encoder).
        if Date().timeIntervalSince(lastEncoderTouch) < 0.25 { return }
        overlayLabel = label; overlayValue = value
        overlayToken += 1
        let tk = overlayToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if self.overlayToken == tk { self.overlayLabel = nil }
        }
    }

    // ---- transport ----
    // MARK: - Transport & MIDI setup

    func togglePlay() { playing ? stop() : play() }

    // ---- MIDI (external input + clock follow) ----
    @Published var midiInputEnabled: Bool =
        (UserDefaults.standard.object(forKey: "polyharmonicon.midiInput") as? Bool) ?? true
    @Published var midiSyncEnabled: Bool =
        UserDefaults.standard.bool(forKey: "polyharmonicon.midiSync")
    @Published var midiClockOutEnabled: Bool =
        UserDefaults.standard.bool(forKey: "polyharmonicon.midiClockOut")
    private var midiGateIds: [Int: Int] = [:]   // held external notes → open gates

    func setupMIDI() {
        let midi = MIDIEngine.shared
        midi.onNoteOn = { [weak self] note, vel in self?.midiNoteOn(note, velocity: vel) }
        midi.onNoteOff = { [weak self] note in self?.midiNoteOff(note) }
        // A controller unplugged mid-hold never sends its note-offs — release what it was holding.
        midi.onSetupChanged = { [weak self] in self?.releaseAllMIDINotes() }
        midi.onClockPulse = { [weak self] ht in self?.midiClockPulse(hostTime: ht) }
        midi.onTransport = { [weak self] t in
            guard let self, self.midiSyncEnabled else { return }
            switch t {
            case .start, .cont:
                // MIDI spec: the first clock AFTER Start is beat 1. Arm, and start on that pulse
                // (fallback: free-run if no clock follows within half a second).
                if self.playing { self.stop() }
                self.syncArmed = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, self.syncArmed else { return }
                    self.syncArmed = false
                    self.play()
                }
            case .stop:  if self.playing { self.stop() }
            }
        }
        midi.start()
    }

    /// External MIDI note → the selected track: pitched engines play gated (sustain until the
    /// matching note-off); drum tracks map note 36 (C1) upward across the pads.
    func midiNoteOn(_ note: Int, velocity: Double) {
        guard midiInputEnabled else { return }
        let t = track
        SynthEngine.shared.start()
        if trackTypes[t] == "drum" {
            playDrum(((note - 36) % 16 + 16) % 16, t, max(0.1, velocity))
            return
        }
        guard trackTypes[t] == "melodic" || trackTypes[t] == "chord" else { return }
        let freq = 440.0 * pow(2.0, Double(note - 69) / 12.0)
        if let old = midiGateIds.removeValue(forKey: note) { releaseGate(old) }   // re-strike, no stuck twin
        let g = nextGateId()
        midiGateIds[note] = g
        let (p1, p2) = resolveSynth(t)
        withGate(g) { playPitched(track: t, freq: freq, level: max(0.1, velocity), p1: p1, p2: p2) }
    }
    func midiNoteOff(_ note: Int) {
        if let g = midiGateIds.removeValue(forKey: note) { releaseGate(g) }
    }
    // ---- MIDI SYNC: lock the step grid to external clock ----
    private(set) var clockFollower = MIDIClockFollower()
    var syncArmed = false            // Start received; the next pulse is beat 1
    private var syncLocked = false   // steps are being placed on the external grid
    private var syncAnchorPulse = 0  // pulse index of step 0 of this run
    private var syncStepCount = 0    // steps since the anchor

    func midiClockPulse(hostTime: UInt64) {
        guard midiSyncEnabled else { return }
        let s = SynthEngine.shared.sample(forHostTime: hostTime)
        if clockFollower.gapSamples != SynthEngine.shared.currentSampleRate * 0.5 {
            clockFollower = MIDIClockFollower(sampleRate: SynthEngine.shared.currentSampleRate)
        }
        clockFollower.pulse(atSample: s)
        // Tempo readout / tempo-synced FX follow the external clock (display is whole BPM; the grid
        // itself uses the exact fitted pulse period).
        if let b = clockFollower.bpm(sampleRate: SynthEngine.shared.currentSampleRate) {
            let bi = min(250, max(40, Int(b.rounded())))
            if bi != bpm { bpm = bi; pushFX() }
        }
        if syncArmed {
            syncArmed = false
            syncAnchorPulse = clockFollower.lastIndex
            play(firstStepAt: s)
        }
    }

#if DEBUG
    func setClockFollowerForTesting(_ f: MIDIClockFollower) { clockFollower = f }
    var nextStepSampleForTesting: Double { nextStepSample }
#endif
    /// The first external 16th (a pulse index divisible by 6) at or after `earliest`, if clock runs.
    func firstSyncedSixteenth(notBefore earliest: Double) -> (pulse: Int, sample: Double)? {
        guard clockFollower.hasTempo else { return nil }
        var p = max(0, clockFollower.lastIndex + 1)
        p += (6 - p % 6) % 6
        for _ in 0..<4096 {                                  // bounded: ≤ ~170 beats ahead
            guard let at = clockFollower.predict(pulse: p) else { return nil }
            if at >= earliest { return (p, at) }
            p += 6
        }
        return nil
    }

    /// Pulse-grid position for step `n` of the locked run (nil → fall back to the internal tempo).
    private func syncedStepSample(_ n: Int) -> Double? {
        clockFollower.predict(pulse: syncAnchorPulse + 6 * n)
    }

    func releaseAllMIDINotes() {
        for g in midiGateIds.values { releaseGate(g) }
        midiGateIds.removeAll()
    }

    // ---- tap tempo (SHIFT + PLAY) ----
    private var tapTimes: [Date] = []
    /// Average the last few tap intervals into a BPM; a >2 s pause starts a fresh count.
    func tapTempo() {
        let now = Date()
        if let last = tapTimes.last, now.timeIntervalSince(last) > 2 { tapTimes.removeAll() }
        tapTimes.append(now)
        if tapTimes.count > 5 { tapTimes.removeFirst(tapTimes.count - 5) }
        guard tapTimes.count >= 2 else { showOverlay("TAP TEMPO", "TAP…"); return }
        let intervals = zip(tapTimes.dropFirst(), tapTimes).map { $0.timeIntervalSince($1) }
        let avg = intervals.reduce(0, +) / Double(intervals.count)
        let b = min(250, max(40, Int((60.0 / avg).rounded())))
        setBPM(b)
        showOverlay("TAP TEMPO", "\(b) BPM")
    }

    /// Arm/disarm recording. Arming while stopped starts the transport so that
    /// pads played in PLAY mode are captured immediately (overdub recording).
    func toggleRecord() {
        recording.toggle()
        if recording && !playing { play() }
    }

    /// ARM (v2 transport): arm recording for a pre-roll punch without starting transport.
    /// Hitting play then count-ins (if enabled) before capture begins on the unified grid.
    func toggleArm() {
        recording.toggle()
        showOverlay("RECORD", recording ? "ARMED" : "OFF")
    }

    // ---- SHIFT layer helpers ----
    func toggleShift() { shift.toggle() }

    /// Cycle a track's type (A5: triggered by holding the track button + an octave button).
    func cycleTrackType(_ i: Int, forward: Bool = true) {
        let order = AppState.engineTypeOrder
        let cur = order.firstIndex(of: trackTypes[i]) ?? 0
        let nxt = (cur + (forward ? 1 : order.count - 1)) % order.count
        setTrackType(i, order[nxt])
        showOverlay("TRK \(i + 1) TYPE", trackTypes[i].uppercased())
    }

    /// A physical octave button (A2). While a track is held it cycles that track's type (A5);
    /// otherwise it shifts the selected track's playable octave (melodic/chord only).
    func octaveButton(_ delta: Int) {
        // v9: the hold-track+octave type-cycle gesture is RETIRED — track type & engine are set in
        // the ENGINE display group now. Octave keys only page (SHIFT) or shift the playable octave.
        if shift { pageStep(delta); return }   // SHIFT + octave = page / FX-slot stepper (replaces the page encoder)
        if trackTypes[track] == "drum" || trackTypes[track] == "texture" {
            showOverlay("OCTAVE", "MEL / CHORD ONLY"); return }
        adjustOctave(track, delta > 0 ? 1 : -1)
    }

    // ---- page / FX-slot paging (driven by SHIFT + octave buttons) ----
    // Mirrors the retired page-encoder: 4 seq pages in the sequencer, 4 FX slots in FX mode,
    // 3 knob sub-pages in any other edit mode. The current value reads out in the display.
    var isFxMode: Bool { mode == .FX }
    var pageMax: Int {
        switch mode {
        case .none:   return 3      // 4 sequencer view-pages (64 steps / 16)
        case .FX:     return fxPageCount - 1   // 6 insert slots + 6 FX LFOs
        case .ENGINE: return 0      // single page of track-defining controls
        case .SCALE:  return 0      // single page: root · scale
        case .PTRN:   return 0      // display panel (bank + chain)
        case .SOUND:  return soundEncoderDriven(track) ? soundPageNames.count - 1 : 0
        default:      return 2
        }
    }
    /// Name of the active page within the current group (for the display indicator).
    var currentPageLabel: String {
        switch mode {
        case .SOUND where soundEncoderDriven(track):
            return soundPageNames[min(page, soundPageNames.count - 1)]
        case .FX:     return page < 6 ? "SLOT \(min(page, 5) + 1)" + (fxHasBankB(fxChains[track][min(page, 5)]) ? (fxBank == 1 ? "·B" : "·A") : "") : "FX LFO \(page - 5)"
        case .MIX:    return AppState.mixPageNames[min(page, AppState.mixPageNames.count - 1)]
        case .SCALE:  return "KEY"
        case .PTRN:   return ptrnChainView ? "CHAIN" : "BANK"
        case .ENGINE: return "MAIN"
        default:      return pageLegend
        }
    }
    var pageCur: Int {
        if mode == .none { return min(seqPage[track], pageMax) }
        return min(page, pageMax)
    }
    var pageLegend: String { isFxMode ? "SLOT" : "PAGE" }
    func setPageValue(_ p: Int) {
        let v = max(0, min(pageMax, p))
        if mode == .none { seqPage[track] = v; showOverlay("VIEW PAGE", "PAGE \(v + 1)") }
        else if isFxMode {
            // Re-selecting the slot you are on flips a delay-family slot between its two encoder banks (A: first six parameters, B: the rest).
            if v == page && v < 6 && fxHasBankB(fxChains[track][v]) {
                fxBank = fxBank == 0 ? 1 : 0
                showOverlay("SLOT \(v + 1)", fxBank == 1 ? "BANK B" : "BANK A")
                return
            }
            if v != page { fxBank = 0 }
            page = v; selectedFxSlot = min(v, 5)
            showOverlay("FX", v < 6 ? "SLOT \(v + 1)" : "FX LFO \(v - 5)")
        }
        else { page = v; showOverlay("PAGE", "\(v + 1)") }
    }
    func pageStep(_ delta: Int) { setPageValue(pageCur + delta) }

    // ---- direct page access: HOLD a mode button + tap a pad (Elektron-style page keys) ----
    // Deep groups (FM has 11 SOUND pages) were reachable only by stepping SHIFT+octave one page
    // at a time. Holding the mode button turns the 4×8 pad surface into that group's page map.
    @Published var pageJumpMode: Mode? = nil
    private var modePressToken = 0
    private var modePressWasActive = false
    private var pageJumpedThisHold = false

    /// Mode button pressed: enter the group immediately (no tap delay); arm the page map if held.
    func modeButtonDown(_ m: Mode) {
        modePressWasActive = (mode == m)
        pageJumpedThisHold = false
        if mode != m { mode = m }
        modePressToken &+= 1
        let token = modePressToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, token == self.modePressToken, self.mode == m, self.pageMax > 0 else { return }
            self.pageJumpMode = m
        }
    }
    /// Released: a quick tap on the already-active group still returns home (SEQ), as before.
    func modeButtonUp(_ m: Mode) {
        modePressToken &+= 1
        let pickerWasOpen = pageJumpMode != nil
        pageJumpMode = nil
        if modePressWasActive && !pickerWasOpen && !pageJumpedThisHold && m != .none { mode = .none }
    }
    /// Page names for the held group's page map (pad i = page i).
    var pageJumpNames: [String] {
        switch mode {
        case .SOUND: return soundEncoderDriven(track) ? soundPageNames : []
        case .FX:    return (0..<fxPageCount).map { $0 < 6 ? "SLOT \($0 + 1)" : "LFO \($0 - 5)" }
        case .MIX:   return AppState.mixPageNames
        case .none:  return (0...3).map { "\($0 * 16 + 1)–\($0 * 16 + 16)" }
        default:     return []
        }
    }
    func jumpToPage(_ i: Int) {
        guard i >= 0, i <= pageMax else { return }
        setPageValue(i)
        pageJumpedThisHold = true
    }

    // ---- system menu ----
    // Chord-track actions (RESOLVE HOME, EXPORT) live here now that the well is pads-only (A7/A8).
    var menuItems: [String] {
        var items = ["PROJECT SLOT", "SAVE PROJECT", "LOAD PROJECT", "UNDO", "CLEAR PATTERN (ALL TRACKS)",
                     "CLEAR CURRENT TRACK"] + generativeMenuItems + ["DICE",
                     "INIT SOUND PARAMS", "METRONOME", "COUNT IN", "MIDI INPUT", "MIDI SYNC",
                     "MIDI CLOCK OUT"]
        if trackTypes[track] == "chord" { items += ["RESOLVE HOME", "FIT CHORD LOOP"] }
        if trackTypes[track] == "drum" && trackHasSample(track) {
            let modeStr = drumShowSamples[track] ? "SYNTH KIT" : "SAMPLES"
            items += ["DRUM PAD VIEW: \(modeStr)"]
        }
        if !sampleLibrary.isEmpty { items += ["CLEAR SAMPLES (\(sampleLibrary.count))"] }   // Part C: free space
        items += ["TRACK PAGE"]                                                               // the eight selectors address tracks 1–8 or 9–16
        items += ["WAVETABLE LIBRARY (\(wavetableLibrary.count))"]                            // v4 Phase 4
        return items
    }

    func menuItemLabel(_ i: Int) -> String {
        switch menuItems[i] {
        case "PROJECT SLOT":
            return "PROJECT SLOT: \(projectSlot + 1)/8\(projectSlotHasData(projectSlot) ? "" : " (EMPTY)")"
        case "SAVE PROJECT": return "SAVE PROJECT → \(projectSlot + 1)"
        case "LOAD PROJECT": return "LOAD PROJECT ← \(projectSlot + 1)"
        case "METRONOME": return "METRONOME: \(metronome ? "ON" : "OFF")"
        case "COUNT IN":  return "COUNT IN: \(countIn ? "ON" : "OFF")"
        case "DICE":      return "DICE: \(dicePeriod == 0 ? "FREE" : "REPEAT \(dicePeriod) LOOP\(dicePeriod > 1 ? "S" : "")")"
        case "MIDI INPUT":
            let src = MIDIEngine.shared.sourceCount
            return "MIDI INPUT: \(midiInputEnabled ? (src > 0 ? "ON (\(src) SRC)" : "ON (NO SRC)") : "OFF")"
        case "MIDI SYNC": return "MIDI SYNC: \(midiSyncEnabled ? "EXT CLOCK" : "OFF")"
        case "MIDI CLOCK OUT": return "MIDI CLOCK OUT: \(midiClockOutEnabled ? "SEND" : "OFF")"
        case "TRACK PAGE": return "TRACK PAGE: \(trackPage * AppState.tracksPerPage + 1)–\((trackPage + 1) * AppState.tracksPerPage)"
        case "UNDO":      return hasUndo ? "UNDO: READY" + (undoDepth > 1 ? " (\(undoDepth))" : "") : "UNDO: —"
        default:          return genMenuLabel(menuItems[i]) ?? menuItems[i]
        }
    }

    func toggleMenu() { menuOpen.toggle(); menuCursor = 0 }
    func menuMove(_ d: Int) { menuCursor = max(0, min(menuItems.count - 1, menuCursor + d)) }

    // ---- FX slot editing via the utility bar (A1) ----
    // menu = open the selected slot's effect list, up/down = navigate, enter = commit.
    func toggleFxPicker() {
        fxPickerOpen.toggle()
        if fxPickerOpen {
            let cur = fxChains[track][selectedFxSlot].type
            fxPickerCursor = fxTypes.firstIndex { $0.id == cur } ?? 0
        }
    }
    func fxPickerMove(_ d: Int) { fxPickerCursor = max(0, min(fxTypes.count - 1, fxPickerCursor + d)) }
    func fxPickerEnter() {
        let ft = fxTypes[fxPickerCursor]
        changeFxType(selectedFxSlot, ft.id)
        showOverlay("FX SLOT \(selectedFxSlot + 1)", ft.label)
        fxPickerOpen = false
    }
    /// Encoder push in FX mode: clear the selected slot back to empty.
    func resetFxSlot() {
        changeFxType(selectedFxSlot, "none")
        showOverlay("FX SLOT \(selectedFxSlot + 1)", "RESET")
    }

    func menuEnter() {
        switch menuItems[menuCursor] {
        case "PROJECT SLOT": cycleProjectSlot()          // stay open (cycle 1…8)
        case "TRACK PAGE": toggleTrackPage()             // stay open (tracks 1–8 ↔ 9–16)
        case "SAVE PROJECT":
            // Success text only on success — a failure keeps its reason on the display.
            if saveProject() { showOverlay("MENU", "SAVED → SLOT \(projectSlot + 1)") }
            menuOpen = false
        case "LOAD PROJECT":
            if loadProject() { showOverlay("MENU", "LOADED ← SLOT \(projectSlot + 1)") }
            menuOpen = false
        case "UNDO":
            if hasUndo { undo() } else { showOverlay("UNDO", "NOTHING TO UNDO") }
            menuOpen = false
        case "CLEAR PATTERN (ALL TRACKS)":   // the current pattern only — the bank is untouched
            captureUndoSnapshot(); touchAuthoredAll()
            seqs = emptySeqs(); seqOct = emptyOcts()
            for t in 0..<AppState.trackCount { resetStepDetail(track: t) }
            releaseAllChordGates()
            chordTrackProgression = Array(repeating: nil, count: AppState.trackCount)
            showOverlay("MENU", "PATTERN CLEARED"); menuOpen = false
        case "CLEAR CURRENT TRACK":
            clearTrack(); menuOpen = false
        case "DICE":                                     // stay open (cycle FREE/1/2/4/8)
            let opts = [0, 1, 2, 4, 8]
            let cur = opts.firstIndex(of: dicePeriod) ?? 0
            dicePeriod = opts[(cur + 1) % opts.count]
        case "INIT SOUND PARAMS": initSoundParams(); menuOpen = false
        case "METRONOME": metronome.toggle()             // stay open (toggle)
        case "COUNT IN": countIn.toggle()                // stay open (toggle)
        case "RESOLVE HOME": resolveHome(); menuOpen = false
        case "FIT CHORD LOOP": exportProgressionToSequencer(); menuOpen = false
        case let x where x.hasPrefix("DRUM PAD VIEW"):
            toggleDrumShowSamples()
            menuOpen = false
        case let x where x.hasPrefix("CLEAR SAMPLES"):
            sampleLibrary.removeAll()
            trackSampleIds = (0..<AppState.trackCount).map { _ in Array(repeating: nil, count: 16) }
            for t in 0..<AppState.trackCount { reloadSampleForTrack(track: t) }   // engines drop the old buffers too
            pushAllGranularBuffers(); pushGranular()
            purgeUnreferencedSampleFiles()                       // actually free the space
            showOverlay("SAMPLES", "LIBRARY CLEARED"); menuOpen = false
        case let x where x.hasPrefix("WAVETABLE LIBRARY"):
            libraryOpen = true; menuOpen = false
        case "MIDI INPUT":
            midiInputEnabled.toggle()                    // stay open (toggle)
            UserDefaults.standard.set(midiInputEnabled, forKey: "polyharmonicon.midiInput")
            if !midiInputEnabled { releaseAllMIDINotes() }
        case "MIDI SYNC":
            midiSyncEnabled.toggle()                     // stay open (toggle)
            UserDefaults.standard.set(midiSyncEnabled, forKey: "polyharmonicon.midiSync")
            if !midiSyncEnabled { syncLocked = false; syncArmed = false; clockFollower.reset() }
        case "MIDI CLOCK OUT":
            midiClockOutEnabled.toggle()                 // stay open (toggle)
            UserDefaults.standard.set(midiClockOutEnabled, forKey: "polyharmonicon.midiClockOut")
            if !midiClockOutEnabled, playing { MIDIEngine.shared.transportStop() }
        default:
            let r = genMenuEnter(menuItems[menuCursor])
            if !r.handled || r.closes { menuOpen = false }
        }
    }

    private func initSoundParams() {
        if trackTypes[track] == "drum" {
            drumParams[track] = (0..<16).map { _ in DrumRawParams() }
        } else {
            tracks[track] = TrackSynth()
        }
        showOverlay("MENU", "SOUND INIT")
    }

    static let fillNames = ["BUILD", "ROLL", "HALF-TIME", "DBL-TIME", "REVERSE", "FREEZE", "SCRAMBLE", "DROP"]
    static let perfFxNames = ["MUTE", "TRANCE GATE", "FILTER FALL", "RISER", "CRUSH", "STUTTER", "SPIRAL DN", "SPIRAL UP"]

    func startFill(_ index: Int) {
        activeFill = index
        activeFillTrack = track
        fillHoldStart = Date()
        fillHalfToggle = false
        if index < AppState.fillNames.count {
            showOverlay("FILL", AppState.fillNames[index])
        }
    }

    func stopFill() {
        // DROP payoff: releasing near the downbeat lands a cymbal accent on the fill track.
        if playing, activeFill == 7, trackTypes[activeFillTrack] == "drum", !muted[activeFillTrack] {
            let pos = ((playCol[activeFillTrack] % 16) + 16) % 16
            if pos >= 14 || pos <= 1 { playDrum(13, activeFillTrack, 0.95) }   // CYMBAL
        }
        activeFill = nil
        fillLatched = false
    }

    func startPerfFx(_ index: Int) {
        activePerfFx = index
        activePerfFxTrack = track
        perfFxStart = Date()
        perfFxHitCount = 0
        if index < AppState.perfFxNames.count {
            showOverlay("PERF FX", AppState.perfFxNames[index])
        }
    }

    func stopPerfFx() {
        activePerfFx = nil
        perfFxLatched = false
    }

    // MARK: - Sequencer clock & step engine

    /// `firstStepAt`: a MIDI-sync start — step 0 lands on that sample (the first clock after Start).
    func play(firstStepAt syncedSample: Double? = nil) {
        guard !isBouncing else { return }           // transport is blocked during a bounce
        SynthEngine.shared.start()
        SynthEngine.shared.resumeIfPaused()         // e.g. a DAW's MIDI Start while we're in the background
        lastVoicedFreqs = Array(repeating: [], count: AppState.trackCount)   // fresh voice-leading continuity per run
        resetFollowMemory()                                // FOLLOW's previous-note memory restarts with the transport
        loopLogFilling = Array(repeating: [], count: AppState.trackCount)    // capture log restarts with the transport
        loopLogDone = Array(repeating: [], count: AppState.trackCount)
        playing = true
        playCol = Array(repeating: -1, count: AppState.trackCount)
        pingDir = Array(repeating: 1, count: AppState.trackCount)
        loopCount = Array(repeating: 0, count: AppState.trackCount)
        resetGenerativeRun(keepLoops: false)
        // v5 song chain: arm the loop-boundary walk from the current pattern.
        chainStepCounter = 0
        chainBarLen = chainMasterLen()
        currentChainIndex = 0
        chainPlayingIndex = -1
        ptick = (recording && countIn) ? -16 : 0   // 4-beat count-in before recording
        // Anchor the step grid to the audio clock: the first boundary sits one lookahead ahead,
        // so even the first step's events are scheduled at an exact sample position.
        nextStepSample = Double(SynthEngine.shared.sampleTime())
                       + clockLookahead * SynthEngine.shared.currentSampleRate
        syncLocked = false; syncStepCount = 0
        if midiSyncEnabled {
            if let s = syncedSample {
                nextStepSample = s                           // DAW Start: beat 1 = that pulse
                syncLocked = true
            } else if let at = firstSyncedSixteenth(notBefore: nextStepSample) {
                // PLAY pressed while external clock runs: start on the next 16th of ITS grid.
                syncAnchorPulse = at.pulse; nextStepSample = at.sample; syncLocked = true
            }
        }
        if midiClockOutEnabled {                   // Start lands on the first boundary's host time
            MIDIEngine.shared.transportStart(
                hostTime: SynthEngine.shared.hostTime(forSample: Int64(nextStepSample)))
        }
        tick()                                     // schedules step 0 and arms the chain
    }

    private var ptick = 0

    func stop() {
        if isBouncing { return }                    // ignore manual stop mid-bounce (use CANCEL)
        syncLocked = false; syncArmed = false
        playing = false
        SynthEngine.shared.setFXClock(anchor: 0, samplesPer16th: 0, running: false)
        timer?.cancel(); timer = nil
        SynthEngine.shared.flushScheduled()         // unfired scheduled notes die with the transport
        releaseAllChordGates()                      // sustained (GATE: HOLD) chords release with transport
        dropSequencedChordSources()                 // the sequenced harmony ends with the transport (live pads stay)
        resetFollowMemory()
        for gid in seqGateIds { releaseGate(gid) }  // in-flight held sequencer notes release too
        seqGateIds.removeAll()
        for t in 0..<AppState.trackCount where trackEngine[t] == 5 { midiPanic(t) }   // external instruments stop with transport
        for t in 0..<AppState.trackCount where trackEngine[t] == 6 {      // STOP is the drone's off switch: KEYS notes and the held chord let go
            SynthEngine.shared.droneAllOff(track: t)                         // (a live pad chord still steers FOLLOW: the next chord brings it back)
            droneLastChord[t] = DroneChord()
            SynthEngine.shared.droneChord(track: t, chord: DroneChord())
        }
        if midiClockOutEnabled { MIDIEngine.shared.transportStop() }
        for t in 0..<AppState.trackCount { arpClear(t) }              // arp pools die with the transport
        playCol = Array(repeating: -1, count: AppState.trackCount)
        ptick = 0
        chainPlayingIndex = -1
        scheduleIdleAutosave()                      // crash insurance once things settle
        // Stopped while in the background (e.g. from a DAW over MIDI): nothing left to keep awake for.
#if canImport(UIKit)
        if UIApplication.shared.applicationState == .background { SynthEngine.shared.pauseForBackground() }
#endif
    }

    func restartTimer() { if playing || isBouncing { armNextTick() } }

    /// One-shot timer chain: each tick arms the next against the audio clock, firing one
    /// lookahead before the boundary. The timer only decides WHEN we compute a step — the step's
    /// audible position comes from its scheduled sample time, so timer jitter is inaudible.
    private func armNextTick() {
        guard (playing || isBouncing) && !bounceTailing else { return }   // tail = capture only, no more steps
        timer?.cancel()
        let sr = SynthEngine.shared.currentSampleRate
        let now = Double(SynthEngine.shared.sampleTime())
        let fireIn = max(0.001, (nextStepSample - now) / sr - clockLookahead)
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + fireIn, leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in self?.tick() }
        t.resume()
        timer = t
    }

    /// One clock pulse: handle count-in / metronome, then advance the sequencer — scheduling
    /// everything at the step boundary's exact sample position.
    func tick() {
        SynthEngine.shared.collectGarbage()                   // safely release old buffers on main thread
        // Claim this tick's boundary and advance the grid by pure sample arithmetic. A tick that
        // arrives late (main-thread hitch past its lookahead) degrades to fire-ASAP for that step
        // and re-joins the grid on the next one.
        let sr = SynthEngine.shared.currentSampleRate
        let now = Double(SynthEngine.shared.sampleTime())
        var stepSample = nextStepSample
#if DEBUG
        debugRecordTickLead((stepSample - now) / sr)
#endif
        if syncLocked, !isBouncing, let next = syncedStepSample(syncStepCount + 1) {
            // External clock: the next boundary is where the clock says, not a fixed step length.
            if stepSample <= now { stepSample = 0 }            // late: immediate
            syncStepCount += 1
            nextStepSample = max(next, now)
        } else if stepSample <= now {
            stepSample = 0                                    // late: immediate
            nextStepSample = max(nextStepSample + samplesPerStep, now)
        } else {
            if syncLocked { syncStepCount += 1 }              // no tempo fit yet: internal step length
            nextStepSample += samplesPerStep
        }
        defer { armNextTick() }
        // The sequencer grid for tempo-aligned effects (REVERSE windows, GRANULAR onsets): this step's boundary on the render clock.
        SynthEngine.shared.setFXClock(anchor: stepSample > 0 ? Int64(stepSample) : Int64(nextStepSample - samplesPerStep),
                                      samplesPer16th: samplesPerStep, running: true)
        if isBouncing {                                       // bounce drives its own pattern walk
            withSchedule(Int64(stepSample)) { bounceStep() }  // (captured on the same sample grid)
            return
        }
        // Record quantization references the audible boundary, not the (early) tick.
        lastStepTime = stepSample > 0 ? Date().addingTimeInterval((stepSample - now) / sr) : Date()
        let at = Int64(stepSample)
        // MIDI clock out: 24 PPQN = 6 pulses per sixteenth, host-time-stamped onto this step's
        // sample grid (runs through count-in too, so external gear tempo-locks before the notes).
        if midiClockOutEnabled {
            let base = at > 0 ? at : SynthEngine.shared.sampleTime()
            let spacing = samplesPerStep / 6.0
            for k in 0..<6 {
                let ht = SynthEngine.shared.hostTime(forSample: base + Int64(Double(k) * spacing))
                MIDIEngine.shared.clockPulse(hostTime: ht)
            }
        }
        if ptick % 4 == 0 {                                   // a beat
            let accent = (((ptick % 16) + 16) % 16) == 0
            if metronome || (recording && countIn && ptick < 0) {
                SynthEngine.shared.playMetronomeTick(accent, atSample: at)
            }
        }
        pushGranular()                                        // animate LFO-modulated grain params at step rate
        pushFM()                                              // animate LFO-modulated FM params at step rate
        if ptick < 0 { ptick += 1; return }                   // count-in: hold the sequencer
        withSchedule(at) { step() }
        // v5 song chain: advance through the chain at each master loop boundary.
        chainStepCounter += 1
        if chainStepCounter >= chainBarLen {
            chainStepCounter = 0
            advanceAtLoopBoundary()
        }
        ptick += 1
    }

#if DEBUG
    // ---- DEBUG timing headroom: how much of the lookahead is left when each tick fires.
    // Near 0 (or negative = a late, fire-ASAP step) means the main thread is too busy for the grid.
    private var debugLeadMin = Double.infinity, debugLeadSum = 0.0, debugLeadN = 0, debugLate = 0
    private var debugLeadWindow = Date()
    private func debugRecordTickLead(_ lead: Double) {
        guard ProcessInfo.processInfo.arguments.contains("-POLYHARMONICON_STRESS_PLAY") else { return }
        debugLeadMin = min(debugLeadMin, lead); debugLeadSum += lead; debugLeadN += 1
        if lead <= 0 { debugLate += 1 }
        if Date().timeIntervalSince(debugLeadWindow) >= 2 {
            print(String(format: "[TickLead] ticks %d  min %.1f ms  avg %.1f ms  late %d",
                         debugLeadN, debugLeadMin * 1000, debugLeadSum / Double(max(1, debugLeadN)) * 1000, debugLate))
            debugLeadMin = .infinity; debugLeadSum = 0; debugLeadN = 0; debugLate = 0; debugLeadWindow = Date()
        }
    }

    /// DEBUG launch argument -POLYHARMONICON_STRESS_PLAY: a dense 8-track groove (every engine
    /// family, arp, chords, FX) played at 150 BPM with the full panel on screen, logging headroom.
    func debugStressPlay() {
        setBPM(150)
        let types = ["melodic", "melodic", "melodic", "chord", "drum", "drum", "melodic", "melodic"]
        let engines = [0, 1, 4, 0, 0, 0, 3, 0]
        for t in 0..<types.count {
            setTrackType(t, types[t])
            if types[t] == "melodic" || types[t] == "chord" { setTrackEngine(t, engines[t]) }
            seqLength[t] = 16
            for c in 0..<16 { for r in 0..<8 { seqs[t][r][c] = (c + r * 3 + t) % 3 == 0 } }
            seqGate[t] = Array(repeating: Array(repeating: 2, count: 64), count: AppState.laneRows)
        }
        arpMode[1] = 3
        for t in [0, 2, 6] { changeFxTypeFor(t, 0, "reverb"); changeFxTypeFor(t, 1, "delay") }
        for step in stride(from: 0, to: 16, by: 4) {
            progressionHolder[step] = ChordRef(root: 0, scale: "Minor", degree: step / 4 % 7,
                                               variation: "7th", label: romanLabel("Minor", step / 4 % 7))
            syncChordTrackProgressionStep(track: 3, step: step)
        }
        chordSustain[3] = true; chordStrum[3] = 60
        pushFX(); pushFM(); pushGranular()
        mode = .SOUND
        play()
    }
    /// DEBUG launch argument -POLYHARMONICON_SHOW_DRUMS: a drum track with samples on four pads,
    /// two lanes targeted, pad 2 selected — every drum-well pad state on screen at once.
    func debugShowDrums() {
        let t = 4
        setTrackType(t, "drum")
        let buf = (0..<4800).map { i in Float(sin(Double(i) * 0.07)) * Float(exp(-Double(i) / 900)) }
        let smp = Sample(name: "DBG", sampleRate: 48_000, buffer: buf)
        sampleLibrary.append(smp)
        for slot in 0..<4 { trackSampleIds[t][slot] = smp.id }
        reloadSampleForTrack(track: t)
        drumFxTarget[t] = [true, false, true, false, false, true, false, false]
        selectedSamplePad[t] = 1
        track = t
    }
    /// DEBUG launch argument -POLYHARMONICON_SHOW_PAGEMAP: an FM track with the SOUND page map held.
    func debugShowPageMap() {
        track = 0; setTrackEngine(0, 4); mode = .SOUND; page = 2
        pageJumpMode = .SOUND
    }
    private func changeFxTypeFor(_ t: Int, _ slot: Int, _ type: String) {
        let saved = track; track = t; changeFxType(slot, type); track = saved
    }
#endif

    func step() {
        var next = playCol
        
        // Helper function to advance a track's step index
        func advanceStep(t: Int) -> Int {
            let len = max(1, seqLength[t])
            let prev = next[t]
            var cur = prev
            var dir = seqPlayDir[t]
            // REVERSE fill: flip the walk while held (reverse tracks run forward)
            if trackTypes[t] == "drum", activeFill == 4, activeFillTrack == t {
                dir = (dir == 1) ? 0 : 1
            }
            switch dir {
            case 1: cur = (cur <= 0) ? len - 1 : cur - 1
            case 2:
                cur += pingDir[t]
                if cur >= len { cur = max(0, len - 2); pingDir[t] = -1 }
                else if cur < 0 { cur = min(len - 1, 1); pingDir[t] = 1 }
            case 3: var r = dirRNG(t, len); cur = Int.random(in: 0..<len, using: &r)
            case 4:
                var r = dirRNG(t, len)
                cur += Bool.random(using: &r) ? 1 : -1
                if cur >= len { cur = 0 }; if cur < 0 { cur = len - 1 }
            default: cur = (cur + 1) % len
            }
            // A length shortened mid-play can leave the playhead past the new end (REV walks
            // down from it) — pull it back inside the loop.
            if cur >= len { cur = dir == 1 ? len - 1 : cur % len }
            if cur < 0 { cur = 0 }

            // loop boundary -> advance loop counter and roll mutation (encoder 8)
            let wrapped: Bool
            switch dir {
            case 1: wrapped = (prev == 0)
            case 2, 3, 4: wrapped = (cur == 0 && prev != 0)
            default: wrapped = (prev == len - 1)
            }
            if wrapped && len > 1 {
                loopCount[t] += 1
                loopLogDone[t] = loopLogFilling[t]; loopLogFilling[t] = []   // rotate the capture log
                loopBoundary(t)                                              // MUTATION (legacy) or DRIFT (AppState+Generative.swift)
            }

            return cur
        }
        
        // Pass 1: Resolve and voice chord tracks first (updates activeChordRef / currentChordPCs)
        for t in 0..<AppState.trackCount where trackTypes[t] == "chord" {
            let cur = advanceStep(t: t)
            next[t] = cur

            // A silent or empty chord track is no longer harmony FOLLOW should hear.
            if muted[t] { releaseChordGate(t); dropChordSource(t); continue }
            // No chords at all in this pattern: a HOLD chord from the previous pattern stops here
            // (it would otherwise sustain until the transport stops).
            if !(chordTrackProgression[t]?.contains { $0 != nil } ?? false) { releaseChordGate(t); dropChordSource(t); continue }
            // Chord track driven by an exported progression: voice the chord at this step.
            if let prog = chordTrackProgression[t], !prog.isEmpty {
                let idx = ((cur % prog.count) + prog.count) % prog.count
                if let ref = prog[idx] { voiceChordRefPlayback(ref, track: t, step: idx) }
            }
        }
        
        // Pass 2: Resolve and trigger all other tracks
        for t in 0..<AppState.trackCount where trackTypes[t] != "chord" {
            // Fill transforms (HALF-TIME / DBL-TIME / FREEZE) alter how a drum track walks.
            let fill: Int? = (trackTypes[t] == "drum" && activeFillTrack == t) ? activeFill : nil
            var extraStep: Int? = nil                    // DBL-TIME: second step fired mid-tick
            let cur: Int
            switch fill {
            case 2:                                      // HALF-TIME: advance every other tick
                fillHalfToggle.toggle()
                if fillHalfToggle { continue }           // hold this tick: no advance, no fire
                cur = advanceStep(t: t)
            case 3:                                      // DBL-TIME: two steps per tick
                cur = advanceStep(t: t)
                next[t] = cur
                extraStep = advanceStep(t: t)
            case 5:                                      // FREEZE: loop the current step
                cur = max(0, next[t])
            default:
                cur = advanceStep(t: t)
            }
            next[t] = extraStep ?? cur

            // Texture tracks don't fire notes — they drive the automation lane and hold otherwise.
            if trackTypes[t] == "texture" { if !muted[t] { applyTexAuto(t, step: cur) }; continue }
            if muted[t] { continue }

            // Swing (structural): push off-beat (odd) steps late by a sample offset on the grid.
            let swingDelay = (seqSwing[t] > 0 && cur % 2 == 1)
                ? stepMs / 1000.0 * Double(seqSwing[t]) / 100.0 * 0.5 : 0
            if swingDelay > 0 {
                withSchedule(schedOffset(swingDelay)) { fireStepForTrack(t, cur) }
            } else {
                fireStepForTrack(t, cur)
            }
            if let ex = extraStep {                      // DBL-TIME: the off-grid half
                withSchedule(schedOffset(stepMs / 2000.0)) { fireStepForTrack(t, ex) }
            }
        }
        // Arpeggiator: every track's step has resolved (pools are filled for this boundary) —
        // run each arp's clock window and schedule its hits on the same sample grid.
        for t in 0..<AppState.trackCount where !arpPool[t].isEmpty || arpActive(t) {
            arpTick(t, curStep: max(0, next[t]))
        }
        playCol = next
    }

    /// Fire one resolved step for a track, routing through any active drum fill.
    private func fireStepForTrack(_ t: Int, _ cur: Int) {
        if trackTypes[t] == "drum", let fill = activeFill, activeFillTrack == t {
            switch fill {
            case 0, 1:      // BUILD / ROLL — inject on the fill lanes, pattern continues elsewhere
                isTriggeringFill = true
                triggerFillStep(track: t, fill: fill, step: cur)
                isTriggeringFill = false
                for r in litRows(t, cur) where !drumFxTarget[t][r % 8] {
                    fireGenerative(track: t, row: r, step: cur)
                }
            case 6:         // SCRAMBLE — full replacement built from the pattern's own lanes
                triggerFillStep(track: t, fill: fill, step: cur)
            case 7:         // DROP — only targeted lanes survive
                for r in litRows(t, cur) where drumFxTarget[t][r % 8] {
                    fireGenerative(track: t, row: r, step: cur)
                }
            default:        // transforms fire the pattern as-is
                for r in litRows(t, cur) { fireGenerative(track: t, row: r, step: cur) }
            }
        } else {
            fireRows(t, cur)
        }
    }

    /// The rows sounding at a step: the authored cells as DRIFT sees them (added notes in, removed notes out).
    func litRows(_ t: Int, _ s: Int) -> [Int] {
        guard let v = activeDriftView(t) else { return (0..<AppState.laneRows).filter { seqs[t][$0][s] } }
        return (0..<AppState.laneRows).filter { r in
            let k = r * 64 + s
            if v.removes.contains(k) { return false }
            return seqs[t][r][s] || v.puts[k] != nil
        }
    }

    /// Fire every lit row of the step. A monophonic melodic step whose track has a PITCH / ACCENT loop takes its pitch / velocity from
    /// the cycle instead of its own cell: the cycles advance once per onset, so they phase against the rhythm loop.
    private func fireRows(_ t: Int, _ cur: Int) {
        let rows = litRows(t, cur)
        guard !rows.isEmpty else { return }
        if trackTypes[t] == "melodic", rows.count == 1, pitchLoop[t] > 0 || accentLoop[t] > 0 {
            let c = nextCycle(t)
            fireGenerative(track: t, row: rows[0], step: cur, pitch: c.pitch, accent: c.accent)
            return
        }
        for r in rows { fireGenerative(track: t, row: r, step: cur) }
    }

    /// Lanes a fill plays through: the white-targeted rows, defaulting to the snare lane.
    private func fillLanes(_ t: Int) -> [Int] {
        let lanes = (0..<8).filter { drumFxTarget[t][$0] }
        return lanes.isEmpty ? [1] : lanes
    }

    /// 0…1 escalation over ~2 bars of holding the fill pad.
    private func fillIntensity() -> Double {
        let barSec = stepMs / 1000.0 * 16.0
        return min(1.0, Date().timeIntervalSince(fillHoldStart) / (2.0 * barSec))
    }

    private func triggerFillStep(track t: Int, fill: Int, step cur: Int) {
        let stepInBar = cur % 16
        let p = Double(stepInBar) / 15.0                 // position in the bar 0…1
        let intens = fillIntensity()
        let bank = drumSeqBank[t] * 8
        switch fill {
        case 0: // BUILD — density + velocity climb toward the downbeat, 32nds on the last beat
            let vel = 0.35 + 0.55 * p * (0.6 + 0.4 * intens)
            if stepInBar % 2 == 0 || p > 0.4 || intens > 0.5 {
                for lane in fillLanes(t) { playDrum(lane + bank, t, vel) }
            }
            if stepInBar >= 12 || intens >= 0.9 {
                scheduleFillRetrigger(track: t, fill: fill, vel: vel * 0.85)
            }
        case 1: // ROLL — 32nd-note ratchet with a rising contour
            let vel = 0.4 + 0.5 * p * (0.7 + 0.3 * intens)
            for lane in fillLanes(t) { playDrum(lane + bank, t, vel) }
            scheduleFillRetrigger(track: t, fill: fill, vel: vel * 0.8)
        case 6: // SCRAMBLE — shuffle the lanes the pattern actually uses (seeded under DICE like every other roll)
            var rng = stepRNG(t, row: 77, step: cur, salt: 0x5CA4_B1E0_0000_0001)
            let used = (0..<8).filter { r in seqs[t][r + bank].contains(true) }
            let pool = used.isEmpty ? [0, 1, 2] : used
            let hits = Double.random(in: 0..<1, using: &rng) < 0.3 + 0.4 * intens ? 2 : 1
            for _ in 0..<hits {
                if let lane = pool.randomElement(using: &rng) {
                    playDrum(lane + bank, t, Double.random(in: 0.45...0.9, using: &rng))
                }
            }
        default:
            break
        }
    }

    /// Half-step retrigger (the 32nd between two ticks) for BUILD/ROLL — a half-step sample
    /// offset on the grid (resolved now; a fill released in the last half-step still gets its 32nd).
    private func scheduleFillRetrigger(track t: Int, fill: Int, vel: Double) {
        let bank = drumSeqBank[t] * 8
        withSchedule(schedOffset(stepMs / 2000.0)) {
            isTriggeringFill = true
            for lane in fillLanes(t) { playDrum(lane + bank, t, vel) }
            isTriggeringFill = false
        }
    }

    @Published var muted: [Bool] = Array(repeating: false, count: AppState.trackCount)

    private func trackStepProb(_ t: Int) -> StepProb {
        let trig = Int(moddedParam("seq-\(t)-trigProb", Double(probTrig[t])).rounded())
        let velocity = Int(moddedParam("seq-\(t)-velProb", Double(probVelocity[t])).rounded())
        let octave = Int(moddedParam("seq-\(t)-octProb", Double(probOctave[t])).rounded())
        let note = Int((moddedParam("seq-\(t)-noteProb", Double(probNote[t]) * 20).rounded() / 20).rounded())
        let ratchet = Int(moddedParam("seq-\(t)-ratchProb", Double(probRatchet[t])).rounded())
        return StepProb(trig: max(0, min(100, trig)),
                        velocity: max(0, min(100, velocity)),
                        octave: max(0, min(100, octave)),
                        note: max(0, min(5, note)),
                        ratchet: max(0, min(100, ratchet)),
                        condition: seqCondition[t])
    }

    /// Per-step dice. DICE = FREE seeds fresh entropy every fire (today's behavior); otherwise
    /// the seed is stable for `dicePeriod` loops, so the same "random" variation repeats before
    /// re-rolling — probability reads as arrangement instead of noise.
    func stepRNG(_ t: Int, row: Int, step si: Int, salt: UInt64 = 0) -> SplitMix64 {
        guard dicePeriod > 0 else { return SplitMix64(seed: UInt64.random(in: UInt64.min...UInt64.max)) }
        let bucket = UInt64(max(0, loopCount[t]) / dicePeriod)
        var seed = projectSeed ^ salt ^ (UInt64(activePattern) &* 0xD6E8FEB86659FD93)
        seed ^= UInt64(t) &* 0x9E3779B97F4A7C15
        seed ^= UInt64(row) &* 0xC2B2AE3D27D4EB4F
        seed ^= UInt64(si) &* 0x165667B19E3779F9
        seed ^= bucket &* 0x27D4EB2F165667C5
        return SplitMix64(seed: seed)
    }

    /// Fire one authored step, honouring its micro-timing: nudged hits are re-dispatched late
    /// by their % of a step (stacks with track swing, which delays the whole odd column).
    /// HUMAN adds a random late push on top (≤25% of a step at full tilt; seeded under DICE).
    // MARK: - Generative / mutation / conditions

    private func fireGenerative(track t: Int, row: Int, step si: Int, pitch: PitchCell? = nil, accent: Double? = nil) {
        let ci = cellInfo(t, row, si)
        var delayFrac = Double(ci.nudge) / (100.0 * Double(AppState.nudgeUnit))
        if probTime[t] > 0 {
            // one push per STEP on a melodic track (a stacked chord keeps its shape), one per lane on drums
            var rng = stepRNG(t, row: trackTypes[t] == "drum" ? row : 0, step: si, salt: 0xF10E_5EED_F10E_5EED)
            delayFrac += Double.random(in: 0...1, using: &rng) * Double(probTime[t]) / 100.0 * 0.25
        }
        guard delayFrac > 0.001 else { fireGenerativeNow(track: t, row: row, step: si, pitch: pitch, accent: accent); return }
        withSchedule(schedOffset(stepMs / 1000.0 * delayFrac)) {
            fireGenerativeNow(track: t, row: row, step: si, pitch: pitch, accent: accent)
        }
    }

    /// Resolve every generative gate for one authored step, then fire (possibly ratcheted).
    private func fireGenerativeNow(track t: Int, row: Int, step si: Int, pitch: PitchCell? = nil, accent: Double? = nil) {
        let isDrum = trackTypes[t] == "drum"
        var rng = stepRNG(t, row: row, step: si)
        let ci = cellInfo(t, row, si)
        let pr: StepProb
        if isDrum {
            let d = drumProb[t][row]
            let trigVal = moddedParam("seq-\(t)-drum-\(row)-trig", Double(d.trig))
            let velocityVal = moddedParam("seq-\(t)-drum-\(row)-vel", Double(d.velocity))
            let octaveVal = moddedParam("seq-\(t)-drum-\(row)-oct", Double(d.octave))
            let noteVal = moddedParam("seq-\(t)-drum-\(row)-note", Double(d.note) * 20) / 20
            let ratchetVal = moddedParam("seq-\(t)-drum-\(row)-ratch", Double(d.ratchet))

            let trackTrig = moddedParam("seq-\(t)-trigProb", Double(probTrig[t]))
            let trackVelocity = moddedParam("seq-\(t)-velProb", Double(probVelocity[t]))
            let trackOctave = moddedParam("seq-\(t)-octProb", Double(probOctave[t]))
            let trackNote = moddedParam("seq-\(t)-noteProb", Double(probNote[t]) * 20) / 20
            let trackRatchet = moddedParam("seq-\(t)-ratchProb", Double(probRatchet[t]))

            let trig = max(Int(trigVal.rounded()), Int(trackTrig.rounded()))
            let velocity = max(Int(velocityVal.rounded()), Int(trackVelocity.rounded()))
            let octave = max(Int(octaveVal.rounded()), Int(trackOctave.rounded()))
            let note = max(Int(noteVal.rounded()), Int(trackNote.rounded()))
            let ratchet = max(Int(ratchetVal.rounded()), Int(trackRatchet.rounded()))
            let condition = d.condition > 0 ? d.condition : seqCondition[t]

            pr = StepProb(trig: max(0, min(100, trig)),
                          velocity: max(0, min(100, velocity)),
                          octave: max(0, min(100, octave)),
                          note: max(0, min(5, note)),
                          ratchet: max(0, min(100, ratchet)),
                          condition: condition)
        } else {
            pr = trackStepProb(t)
        }

        // CONDITION × TRIG — both gates must pass (§3.5). A per-step condition overrides
        // the lane/track rule (precedence: step → lane → track).
        let stepCond = ci.cond
        let condition = stepCond > 0 ? stepCond - 1 : pr.condition
        guard conditionPasses(condition, loop: loopCount[t], visit: loopCount[t] - patternVisitBase[t], track: t, using: &rng) else { return }
        if pr.trig > 0 && Double.random(in: 0..<100, using: &rng) < Double(pr.trig) { return }   // step drops

        // VELOCITY (encoder 3) — jitter the stored mid velocity within a cap. An ACCENT loop supplies the base velocity.
        var vel = accent ?? ci.vel
        if pr.velocity > 0 { vel += Double.random(in: -1...1, using: &rng) * Double(pr.velocity) / 100 * 0.45 }
        vel = max(0.05, min(1.0, vel))

        // OCTAVE (4) + NOTE ZONE (5) — melodic only; always stays in scale.
        // Base octave = the per-step octave captured at pick-and-place / record time; a PITCH loop supplies the whole pitch.
        let baseRow = pitch?.row ?? row
        var degree = 7 - baseRow
        var oct = isDrum ? 0 : (pitch?.oct ?? ci.oct)
        let baseSemi = isDrum ? 0 : (pitch?.semi ?? ci.semi)
        if !isDrum {
            if pr.octave > 0 && Double.random(in: 0..<100, using: &rng) < Double(pr.octave) {
                oct += Bool.random(using: &rng) ? 1 : -1
            }
            (degree, oct) = applyNoteZone(pr.note, degree: degree, oct: oct, using: &rng)
        }

        // Log the resolved hit so CAPTURE / KEEP can commit what was actually heard (fills and
        // bounces don't pollute the log; ratchet bursts flatten to their first hit).
        let keptPitch = !isDrum && degree == 7 - baseRow
        if !isBouncing && !isTriggeringFill {
            let logRow = isDrum ? row : max(0, min(7, 7 - degree))
            loopLogFilling[t].append(LoopHit(row: logRow, step: si, vel: vel,
                                             oct: isDrum ? 0 : max(-4, min(4, oct)),
                                             gate: isDrum ? 0 : ci.gate, semi: keptPitch ? baseSemi : 0, nudge: ci.nudge, cond: ci.cond))
        }

        // Accidental rides the authored note only (a note-zone/octave dice move lands in scale).
        let prevSemi = stepSemi
        stepSemi = keptPitch ? baseSemi : 0
        let prevStepIndex = followStepIndex
        followStepIndex = si
        defer { stepSemi = prevSemi; followStepIndex = prevStepIndex }

        // RATCHET (6) — burst of decaying sub-hits, else a single hit (never silence)
        let count = ratchetCount(pr.ratchet, using: &rng)
        // SPREAD: this step's place in the stereo field — seeded like every other roll (drawn last,
        // so SPREAD never changes what the other dice decide), so DICE repeats it too.
        let prevPan = stepNotePan
        stepNotePan = seqSpread[t] > 0
            ? Float(Double.random(in: -1...1, using: &rng) * Double(seqSpread[t]) / 100 * 0.8) : 0
        defer { stepNotePan = prevPan }
        // An arp deals its own rhythm from the notes pooled: a ratchet must not multiply (or shorten) the pool entry.
        if count <= 1 || (!isDrum && arpCaptures(t)) {
            // Gate length is read from the authored step (before any note-zone remap); ratchet
            // bursts stay one-shot so their sub-hits don't overlap into a sustained drone.
            let gateSteps = isDrum ? 0 : ci.gate
            _ = triggerHit(track: t, row: row, degree: degree, oct: oct, vel: vel, isDrum: isDrum, gateSteps: gateSteps)
        } else {
            let sub = stepMs / 1000.0 / Double(count)
            // The burst is ONE pitch: the first hit resolves it (FOLLOW included) and the sub-hits repeat that frequency, so FOLLOW's
            // memory advances once per step and a tie between two chord tones cannot alternate.
            var f0: Double? = nil
            for k in 0..<count {
                let v = vel * pow(0.72, Double(k))                 // decay across the burst
                if k == 0 {
                    f0 = triggerHit(track: t, row: row, degree: degree, oct: oct, vel: v, isDrum: isDrum)
                } else {
                    withSchedule(schedOffset(sub * Double(k))) {
                        _ = triggerHit(track: t, row: row, degree: degree, oct: oct, vel: v, isDrum: isDrum, reuseFreq: f0)
                    }
                }
            }
        }
    }

    /// Sound one resolved hit. Returns the frequency it played (pitched voices) so a ratchet can repeat it.
    @discardableResult
    private func triggerHit(track t: Int, row: Int, degree: Int, oct: Int, vel: Double, isDrum: Bool,
                            gateSteps: Int = 0, reuseFreq: Double? = nil) -> Double? {
        if isDrum {
            let pad = row                       // drum rows are voices (0…15)
            playDrum(pad, t, vel)
            return nil
        }
        // Arp on: the step feeds the pool for its gate length instead of sounding — the
        // arp clock (arpTick, end of this same step()) deals the actual notes.
        let accidental = stepSemi != 0 ? pow(2.0, Double(stepSemi) / 12.0) : 1
        if arpCaptures(t) {
            if stepSemi != 0 {                     // exact pitch: pool it as a fixed frequency
                arpOrderSeq[t] += 1
                arpPool[t].append(ArpNote(freq: plainFreq(degree, oct) * accidental, vel: vel,
                                          expiry: max(1, gateSteps), order: arpOrderSeq[t]))
            } else {
                arpAddSequenced(t: t, degree: degree, oct: oct, vel: vel, gateSteps: gateSteps)
            }
            return nil
        }
        // An exact pitch (a step with an accidental: recorded, drawn or chromatic) is the player's decision and
        // outranks FOLLOW. Everything else is followed; a beat or a held note is a "strong" step.
        let f = reuseFreq ?? (stepSemi != 0 ? plainFreq(degree, oct) * accidental
                                            : followNote(t, degree, oct, strong: followStepIndex % 4 == 0 || gateSteps >= 3))
        let (p1, p2) = resolveSynth(t)
        if gateSteps > 0 {
            // Hold the note gated for `gateSteps` steps, then release. The audio note-off is
            // scheduled at its exact sample; the wall-clock callback only does bookkeeping and
            // the (timestamped) external MIDI off. The gate is tracked so a transport stop cuts
            // it cleanly (see stop()).
            let gid = nextGateId()
            seqGateIds.append(gid)
            withGate(gid) { playPitched(track: t, freq: f, level: vel, p1: p1, p2: p2) }
            let offAt = schedBase + Int64(Double(gateSteps) * samplesPerStep)
            SynthEngine.shared.noteOff(gateId: gid, atSample: offAt)
            let holdSec = Double(gateSteps) * stepMs / 1000.0
            DispatchQueue.main.asyncAfter(deadline: .now() + holdSec) { [weak self] in
                guard let self else { return }
                self.midiReleaseGate(gid, atSample: offAt)
                self.seqGateIds.removeAll { $0 == gid }
            }
        } else {
            playPitched(track: t, freq: f, level: vel, p1: p1, p2: p2)
        }
        captureScope(t)
        return f
    }

    /// Condition rules in rising rarity (deterministic first, random last). Index 0 = every loop.
    private func conditionPasses(_ rule: Int, loop: Int, visit: Int, track t: Int,
                                 using rng: inout SplitMix64) -> Bool {
        switch rule {
        case 1: return loop % 2 == 0          // every 2nd loop
        case 2: return loop % 3 == 0          // every 3rd
        case 3: return loop % 4 == 0          // every 4th
        case 4: return Double.random(in: 0..<1, using: &rng) < 0.5      // 1-in-2
        case 5: return Double.random(in: 0..<1, using: &rng) < 1.0 / 3  // 1-in-3
        case 6: return Double.random(in: 0..<1, using: &rng) < 0.25     // 1-in-4
        case 7: return visit == 0                                       // 1ST loop of this pattern visit (re-arms on a pattern change)
        case 8: return activeFill != nil && activeFillTrack == t        // only while a fill is held
        default: return true                  // every loop (authored)
        }
    }

    /// Ratchet count for a gate value: 0 -> single hit; otherwise gate, then 2/3/4 sub-hits.
    private func ratchetCount(_ prob: Int, using rng: inout SplitMix64) -> Int {
        guard prob > 0, Double.random(in: 0..<100, using: &rng) < Double(prob) else { return 1 }
        return min(4, 2 + prob / 34)          // 2 .. 4 as the knob climbs
    }

    /// Note-probability stepped zones (§3.4). Every zone resolves within the scale;
    /// CHORD additionally lands on the active chord's tones (falls back to in-scale).
    private func applyNoteZone(_ zone: Int, degree: Int, oct: Int,
                               using rng: inout SplitMix64) -> (Int, Int) {
        switch zone {
        case 1: return (degree, oct + [-1, 0, 1].randomElement(using: &rng)!)   // octave only
        case 2:                                                                  // adjacent — REFLECTS at the ends (it used to clamp, so degrees 0 and 7 stayed put half the time)
            var nd = degree + (Bool.random(using: &rng) ? 1 : -1)
            if nd < 0 { nd = 1 } else if nd > 7 { nd = 6 }
            return (nd, oct)
        case 3: return (Int.random(in: 0...7, using: &rng), oct)                // random in-scale
        case 4: return (Int.random(in: 0...7, using: &rng), oct + [-1, 0, 1].randomElement(using: &rng)!)
        case 5:                                                                  // chord tones
            let candidates = (0...7).filter { d in
                let f = Theory.freq(root: root, scale: scale, degree: d)
                let pc = ((Int((69 + 12 * log2(f / 440)).rounded()) % 12) + 12) % 12
                return currentChordPCs.contains(pc)
            }
            // the NEAREST chord tone (ties by the dice): the line keeps its shape and lands on the chord, instead of leaping to a random one
            if let nearest = candidates.map({ abs($0 - degree) }).min() {
                let tied = candidates.filter { abs($0 - degree) == nearest }
                if let d = tied.randomElement(using: &rng) { return (d, oct) }
            }
            return (Int.random(in: 0...7, using: &rng), oct)                     // no chord → in-scale
        default: return (degree, oct)                                            // off (authored)
        }
    }

    /// Most common octave among a melodic track's lit notes (0 when empty).
    func typicalOctave(_ t: Int) -> Int {
        var counts: [Int: Int] = [:]
        for r in 0..<8 { for c in 0..<64 where seqs[t][r][c] { counts[seqOct[t][r][c], default: 0] += 1 } }
        return counts.max { $0.value < $1.value }?.key ?? 0
    }

    /// Any manual edit to a track's steps makes the current pattern its new mutation home.
    /// Any manual edit of a track's steps makes the current pattern its new home: legacy MUT HOME, the drift run and the pitch /
    /// accent cycles forget the old one, and a derived voice that was edited by hand is yours (its link breaks).
    func touchAuthored(_ t: Int) {
        legacyHome[activePattern * AppState.trackCount + t] = nil
        driftRun[t] = nil; pitchSeqCache[t] = nil; accentSeqCache[t] = nil
        if let l = deriveLink[t], l.pattern == activePattern { deriveLink[t] = nil }
        refreshDerivedVoices(from: t)
    }
    func touchAuthoredAll() {
        for t in 0..<AppState.trackCount {
            legacyHome[activePattern * AppState.trackCount + t] = nil
            driftRun[t] = nil; pitchSeqCache[t] = nil; accentSeqCache[t] = nil
            if let l = deriveLink[t], l.pattern == activePattern { deriveLink[t] = nil }
        }
    }

    // MUTATION (legacy era) and DRIFT (new era) live in AppState+Generative.swift: loopBoundary(_:), mutateNow(track:).

    // ---- editing ----
    // MARK: - Step editing & recording

    func toggleMelStep(_ si: Int) {
        touchAuthored(track)
        let anyOn = (0..<8).contains { seqs[track][$0][si] }
        if anyOn { for r in 0..<8 { seqs[track][r][si] = false } }
        else { seqs[track][0][si] = true }
    }

    func toggleDrumStep(_ row: Int, _ si: Int) { touchAuthored(track); seqs[track][row][si].toggle() }

    // ---- pick-and-place (v2 unified well) ----
    /// Record the last note/sound performed on the bottom surface (pitch row + octave), so the
    /// next top-grid tap places it at the right pitch *and* octave.
    func setLastPlayed(_ t: Int, _ pitchRow: Int, _ oct: Int = 0) {
        lastPlayed[t] = ((pitchRow % 8) + 8) % 8
        lastPlayedOct[t] = oct
    }

    /// Tap a melodic top-grid step: place the last-played pitch + octave there (monophonic per
    /// step), or clear it if that exact pitch already sits on the step. Cursor advances on placement.
    func placeMelStep(_ si: Int) {
        let t = track
        touchAuthored(t)
        let pi = lastPlayed[t]
        if seqs[t][pi][si] {
            seqs[t][pi][si] = false
        } else {
            if !seqPolyMode[t] {
                for r in 0..<8 { seqs[t][r][si] = false }
            }
            seqs[t][pi][si] = true
            seqOct[t][pi][si] = lastPlayedOct[t]
            seqSemi[t][pi][si] = 0
            seqCursor[t] = (si + 1) % max(1, seqLength[t])
        }
    }

    // ---- v9 SEQ hold-to-edit (melodic) ----
    // Press a step: a quick tap toggles/places it (legacy); holding a LIT step engages p-lock editing
    // (the encoders edit that step's velocity/octave) until release.
    func stepPressDown(_ uiRow: Int, _ si: Int) {
        let t = track
        let row = trackTypes[t] == "drum" ? uiRow + drumSeqBank[t] * 8 : uiRow      // drum rows are voices
        let len = seqLength[t]
        guard si < len else { return }
        
        let now = Date()
        if let lastTime = lastStepPressTime, let lastRef = lastStepPressRef,
           lastRef == StepRef(row: row, si: si),
           now.timeIntervalSince(lastTime) < 0.3 {
            // Restore state prior to the first tap to undo Tap 1's action
            if trackTypes[t] == "chord" {
                progressionHolder[si] = doubleTapRestoreChordState
                syncChordTrackProgressionStep(track: t, step: si)
            } else {
                if let savedSeq = doubleTapRestoreSeqState {
                    seqs[t][row][si] = savedSeq
                }
                if let savedOct = doubleTapRestoreOctState {
                    seqOct[t][row][si] = savedOct
                }
            }
            // Toggle focus latch
            toggleLatchedStep(row, si)
            
            // Clear tracking variables so stepPressUp ignores the release
            stepPressStart = nil
            heldStep = nil
            lastStepPressTime = nil
            lastStepPressRef = nil
            return
        }
        
        // Cache states for possible double-tap restoration
        lastStepPressTime = now
        lastStepPressRef = StepRef(row: row, si: si)
        if trackTypes[t] == "chord" {
            doubleTapRestoreChordState = progressionHolder[si]
        } else {
            doubleTapRestoreSeqState = seqs[t][row][si]
            doubleTapRestoreOctState = seqOct[t][row][si]
        }
        
        stepPressStart = now
        if trackTypes[t] == "chord" {
            stepPressWasOn = progressionHolder[si] != nil
        } else {
            stepPressWasOn = seqs[t][row][si]
        }
        heldStep = StepRef(row: row, si: si) // always engage heldStep for both lit and unlit steps!
        stepWasProgrammedDuringHold = false
    }
    
    func stepPressUp(_ uiRow: Int, _ si: Int) {
        defer { heldStep = nil; stepPressStart = nil }
        let t = track
        let row = trackTypes[t] == "drum" ? uiRow + drumSeqBank[t] * 8 : uiRow
        let len = seqLength[t]
        guard si < len else { return }
        
        guard stepPressStart != nil else { return } // Ignores release of double-taps
        if stepWasProgrammedDuringHold { return }
        
        let dur = stepPressStart.map { Date().timeIntervalSince($0) } ?? 0
        if trackTypes[t] == "drum" {
            if dur < 0.3 {
                if shift {
                    armDrumLane(uiRow)
                } else {
                    toggleDrumStep(row, si)
                }
            }
        } else if trackTypes[t] == "chord" {
            if dur < 0.3 {
                if shift {
                    // SHIFT + tap: place selected discovery chord
                    let ref = activeOrTonicChord()
                    progressionHolder[si] = ref
                    syncChordTrackProgressionStep(track: t, step: si)
                    showOverlay("HOLDER \(si + 1)", ref.label.isEmpty ? "SET" : ref.label.uppercased())
                } else {
                    // Normal tap: place last triggered chord on step, or clear if tapping lit row degree
                    let ref = activeOrTonicChord()
                    let litRef = progressionHolder[si]
                    let litDegRow = litRef.map { 7 - ((($0.degree % 7) + 7) % 7) }
                    
                    if litDegRow == row {
                        // Tap lit cell -> clear it
                        progressionHolder[si] = nil
                        syncChordTrackProgressionStep(track: t, step: si)
                        showOverlay("HOLDER \(si + 1)", "CLEAR")
                    } else {
                        // Tap empty cell or different row -> place/overwrite with the last triggered chord
                        progressionHolder[si] = ref
                        syncChordTrackProgressionStep(track: t, step: si)
                        showOverlay("HOLDER \(si + 1)", ref.label.uppercased())
                    }
                }
            }
        } else {
            // melodic track
            if dur < 0.3 {
                touchAuthored(t)
                if seqs[t][row][si] {
                    seqs[t][row][si] = false               // tap lit step → clear it
                } else {
                    if !seqPolyMode[t] {
                        for r in 0..<8 { seqs[t][r][si] = false }
                    }
                    seqs[t][row][si] = true
                    seqOct[t][row][si] = padOctave[t]      // set to active performance octave
                    seqSemi[t][row][si] = 0
                    seqCursor[t] = (si + 1) % max(1, seqLength[t])
                }
            }
        }
    }

    func toggleLatchedStep(_ row: Int, _ si: Int) {
        let target = StepRef(row: row, si: si)
        if latchedStep == target {
            latchedStep = nil
            showOverlay("STEP LATCH", "OFF")
        } else {
            latchedStep = target
            showOverlay("STEP LATCH", "STEP \(si + 1)")
        }
    }

    func recordStepInputMel(pitchRow: Int, oct: Int) {
        let t = track
        
        // Add note to grouping buffer
        stepRecordNotesBuffer[pitchRow] = (pitchRow: pitchRow, oct: oct)
        
        // Start/Reset the 50ms chord grouping timer
        stepRecordTimer?.invalidate()
        stepRecordTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { [weak self] _ in
            guard let self else { return }
            let stepIndex = self.seqCursor[t]
            if !self.seqPolyMode[t] {
                for r in 0..<8 { self.seqs[t][r][stepIndex] = false }
            }
            for (_, note) in self.stepRecordNotesBuffer {
                self.seqs[t][note.pitchRow][stepIndex] = true
                self.seqOct[t][note.pitchRow][stepIndex] = note.oct
            }
            self.stepRecordNotesBuffer.removeAll()
            self.seqCursor[t] = (stepIndex + 1) % max(1, self.seqLength[t])
            self.objectWillChange.send()
        }
    }

    func recordStepInputDrum(lane: Int) {
        let t = track
        let mappedRow = ((lane % AppState.laneRows) + AppState.laneRows) % AppState.laneRows
        
        // Add drum hit to grouping buffer
        stepRecordNotesBuffer[mappedRow] = (pitchRow: mappedRow, oct: 0)
        
        // Start/Reset the 50ms chord grouping timer
        stepRecordTimer?.invalidate()
        stepRecordTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { [weak self] _ in
            guard let self else { return }
            let stepIndex = self.seqCursor[t]
            if !self.seqPolyMode[t] {
                for r in 0..<AppState.laneRows { self.seqs[t][r][stepIndex] = false }
            }
            for (_, note) in self.stepRecordNotesBuffer {
                self.seqs[t][note.pitchRow][stepIndex] = true
            }
            self.stepRecordNotesBuffer.removeAll()
            self.seqCursor[t] = (stepIndex + 1) % max(1, self.seqLength[t])
            self.objectWillChange.send()
        }
    }

    func clearTrack() {
        captureUndoSnapshot(); touchAuthored(track)
        seqs[track] = Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows)
        seqOct[track] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        resetStepDetail(track: track)
        if trackTypes[track] == "chord" {
            // A chord track's steps are its progression.
            releaseChordGate(track)
            chordTrackProgression[track] = nil
            dropChordSource(track)
        }
        latchedStep = nil
        showOverlay("TRACK CLEARED", "T\(track + 1)")
    }

    func programNoteFromPad(pitchRow: Int, oct: Int, semi: Int = 0) {
        let t = track
        guard let hs = heldStep ?? latchedStep else { return }
        // Clear all other rows on this step column for monophonic melodic sequencing
        for r in 0..<8 { seqs[t][r][hs.si] = false }
        seqs[t][pitchRow][hs.si] = true
        seqOct[t][pitchRow][hs.si] = oct
        seqSemi[t][pitchRow][hs.si] = semi
        
        // Shift focus to the new pitch row so p-locks remain active on this step
        if heldStep != nil {
            heldStep = StepRef(row: pitchRow, si: hs.si)
        } else {
            latchedStep = StepRef(row: pitchRow, si: hs.si)
        }
        stepWasProgrammedDuringHold = true
        showOverlay("PROGRAMMED", "\(stepNoteName(pitchRow)) (OCT \(oct > 0 ? "+\(oct)" : "\(oct)"))")
    }

    func programDrumFromPad(lane: Int) {
        let t = track
        guard let hs = heldStep ?? latchedStep else { return }
        let mappedRow = ((lane % AppState.laneRows) + AppState.laneRows) % AppState.laneRows
        seqs[t][mappedRow][hs.si].toggle()
        
        // Shift focus to the new drum lane
        if heldStep != nil {
            heldStep = StepRef(row: mappedRow, si: hs.si)
        } else {
            latchedStep = StepRef(row: mappedRow, si: hs.si)
        }
        stepWasProgrammedDuringHold = true
        let status = seqs[t][mappedRow][hs.si] ? "ON" : "OFF"
        showOverlay(drumNames[lane], "\(status) (STEP \(hs.si + 1))")
    }

    func programChordFromPad(ref: ChordRef) {
        guard let hs = heldStep ?? latchedStep else { return }
        progressionHolder[hs.si] = ref
        // The grid shows the holder; playback reads the track's progression — keep them in step
        // (without this, a chord programmed into a held step showed but never played).
        if trackTypes[track] == "chord" { syncChordTrackProgressionStep(track: track, step: hs.si) }
        stepWasProgrammedDuringHold = true
        showOverlay("PROGRAMMED", ref.label.isEmpty ? "SET" : ref.label.uppercased())
    }

    /// Note name for a melodic sequencer row (degree = 7 − row, mapped through the current scale).
    func stepNoteName(_ row: Int, semi: Int = 0) -> String {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let degree = 7 - row
        let idx = ((degree % iv.count) + iv.count) % iv.count
        return Theory.keys[((root + iv[idx] + semi) % 12 + 12) % 12]
    }
    func stepBanner() -> String {
        guard let hs = heldStep ?? latchedStep else { return "" }
        let t = track
        if trackTypes[t] == "drum" {
            let v = Int(seqVel[t][hs.row][hs.si] * 100)
            return "STEP \(hs.si + 1) · \(drumNames[hs.row]) · vel \(v)%"
        } else if trackTypes[t] == "chord" {
            if let ref = progressionHolder[hs.si] {
                let varStr = ref.variation.map { " · \($0)" } ?? ""
                return "STEP \(hs.si + 1) · \(ref.label.uppercased())\(varStr)"
            } else {
                return "STEP \(hs.si + 1) · EMPTY CHORD"
            }
        } else {
            let v = Int(seqVel[t][hs.row][hs.si] * 100)
            let o = seqOct[t][hs.row][hs.si]
            let oct = o == 0 ? "" : (o > 0 ? " · +\(o)oct" : " · \(o)oct")
            return "STEP \(hs.si + 1) · \(stepNoteName(hs.row)) · vel \(v)%\(oct)"
        }
    }
    func stepValue(_ i: Int) -> Double {
        guard let hs = heldStep ?? latchedStep else { return 0 }
        let t = track
        if trackTypes[t] == "drum" {
            switch i {
            case 0: return seqVel[t][hs.row][hs.si] * 100
            case 1: return Double(seqNudge[t][hs.row][hs.si]) / Double(75 * AppState.nudgeUnit) * 100
            case 2: return Double(seqStepCond[t][hs.row][hs.si]) / 9 * 100
            default: return 0
            }
        } else if trackTypes[t] == "chord" {
            guard let ref = progressionHolder[hs.si] else { return 0 }
            switch i {
            case 0: return Double(ref.degree) / 6.0 * 100
            case 1:
                let vList = chordVariations
                let idx = ref.variation.flatMap { vList.firstIndex(of: $0) } ?? -1
                return Double(idx + 1) / Double(vList.count) * 100
            case 2: return Double(ref.root) / 11.0 * 100
            case 3:
                let scales = Array(Theory.scales.keys).sorted()
                let idx = scales.firstIndex(of: ref.scale) ?? 0
                return Double(idx) / Double(scales.count - 1) * 100
            case 4: return min(100, Double(ref.hold) / Double(AppState.stepGateMax) * 100)
            default: return 0
            }
        } else {
            // Melodic
            switch i {
            case 0: return seqVel[t][hs.row][hs.si] * 100
            case 1: return (Double(seqOct[t][hs.row][hs.si]) + 4) / 8 * 100
            case 2: return Double(7 - hs.row) / 7 * 100
            case 3: return Double(seqNudge[t][hs.row][hs.si]) / Double(75 * AppState.nudgeUnit) * 100
            case 4: return Double(seqStepCond[t][hs.row][hs.si]) / 9 * 100
            case 5: return min(100, Double(seqGate[t][hs.row][hs.si]) / Double(AppState.stepGateMax) * 100)
            default: return 0
            }
        }
    }
    func stepReadout(_ i: Int) -> (name: String, value: String) {
        guard let hs = heldStep ?? latchedStep else { return ("—", "") }
        let t = track
        if trackTypes[t] == "drum" {
            switch i {
            case 0: return ("VEL", "\(Int(seqVel[t][hs.row][hs.si] * 100))%")
            case 1: let n = seqNudge[t][hs.row][hs.si]; return ("NUDGE", n == 0 ? "OFF" : "+\(AppState.nudgeText(n))%")
            case 2: let c = seqStepCond[t][hs.row][hs.si]
                    return ("COND", c == 0 ? "TRK" : AppState.stepCondNames[c - 1])
            default: return ("—", "")
            }
        } else if trackTypes[t] == "chord" {
            guard let ref = progressionHolder[hs.si] else { return ("CHORD", "NONE") }
            switch i {
            case 0: return ("DEGREE", romanLabel(ref.scale, ref.degree))
            case 1: return ("VARIATION", ref.variation ?? "TRIAD")
            case 2: return ("ROOT", Theory.keys[ref.root])
            case 3: return ("SCALE", String(ref.scale.prefix(6)).uppercased())
            case 4: return ("LENGTH", ref.hold == 0 ? "STAB" : "\(ref.hold)ST")
            default: return ("—", "")
            }
        } else {
            // Melodic
            switch i {
            case 0: return ("VEL", "\(Int(seqVel[t][hs.row][hs.si] * 100))%")
            case 1: let o = seqOct[t][hs.row][hs.si]; return ("OCT", o > 0 ? "+\(o)" : "\(o)")
            case 2: return ("NOTE", stepNoteName(hs.row, semi: seqSemi[t][hs.row][hs.si]))
            case 3: let n = seqNudge[t][hs.row][hs.si]; return ("NUDGE", n == 0 ? "OFF" : "+\(AppState.nudgeText(n))%")
            case 4: let c = seqStepCond[t][hs.row][hs.si]
                    return ("COND", c == 0 ? "TRK" : AppState.stepCondNames[c - 1])
            case 5: let g = seqGate[t][hs.row][hs.si]; return ("LENGTH", g == 0 ? "AUTO" : "\(g)ST")
            default: return ("—", "")
            }
        }
    }
    func applyStepEncoder(_ i: Int, _ nb: Double) {
        guard let hs = heldStep ?? latchedStep else { return }
        let t = track
        if trackTypes[t] == "drum" {
            switch i {
            case 0:
                seqVel[t][hs.row][hs.si] = max(0, min(1, nb / 100))
                showOverlay("STEP VEL", "\(Int(nb))%")
            case 1:
                let n = min(75 * AppState.nudgeUnit, max(0, Int((nb / 100 * Double(75 * AppState.nudgeUnit)).rounded())))
                seqNudge[t][hs.row][hs.si] = n
                showOverlay("STEP NUDGE", n == 0 ? "OFF" : "+\(AppState.nudgeText(n))%")
            case 2:
                let c = min(9, max(0, Int((nb / 100 * 9).rounded())))
                seqStepCond[t][hs.row][hs.si] = c
                showOverlay("STEP COND", c == 0 ? "TRACK" : AppState.stepCondNames[c - 1])
            default: break
            }
        } else if trackTypes[t] == "chord" {
            guard var ref = progressionHolder[hs.si] else { return }
            switch i {
            case 0:
                let deg = min(6, max(0, Int((nb / 100 * 6).rounded())))
                ref.degree = deg
                ref.label = romanLabel(ref.scale, deg)
                progressionHolder[hs.si] = ref
                showOverlay("CHORD DEG", ref.label.uppercased())
                voiceChordRef(ref, track: t)
            case 1:
                let vList = chordVariations
                let idx = Int((nb / 100 * Double(vList.count)).rounded()) - 1
                ref.variation = (idx >= 0 && idx < vList.count) ? vList[idx] : nil
                progressionHolder[hs.si] = ref
                showOverlay("CHORD VAR", ref.variation ?? "TRIAD")
                voiceChordRef(ref, track: t)
            case 2:
                let r = min(11, max(0, Int((nb / 100 * 11).rounded())))
                ref.root = r
                progressionHolder[hs.si] = ref
                showOverlay("CHORD ROOT", Theory.keys[r])
                voiceChordRef(ref, track: t)
            case 3:
                let scales = Array(Theory.scales.keys).sorted()
                let idx = min(scales.count - 1, max(0, Int((nb / 100 * Double(scales.count - 1)).rounded())))
                ref.scale = scales[idx]
                ref.label = romanLabel(scales[idx], ref.degree)
                progressionHolder[hs.si] = ref
                showOverlay("CHORD SCALE", String(scales[idx].prefix(8)).uppercased())
                voiceChordRef(ref, track: t)
            case 4:
                let g = min(AppState.stepGateMax, max(0, Int((nb / 100 * Double(AppState.stepGateMax)).rounded())))
                ref.hold = g
                progressionHolder[hs.si] = ref
                showOverlay("CHORD LEN", g == 0 ? "STAB" : "\(g) STEPS")
            default: break
            }
            // Chord p-locks edit progressionHolder; playback reads chordTrackProgression, so mirror
            // the change onto the exported step (also fixes degree/root/etc edits reaching playback).
            syncChordTrackProgressionStep(track: t, step: hs.si)
        } else {
            // Melodic
            switch i {
            case 0:
                seqVel[t][hs.row][hs.si] = max(0, min(1, nb / 100))
                showOverlay("STEP VEL", "\(Int(nb))%")
            case 1:
                let o = min(4, max(-4, Int((nb / 100 * 8).rounded()) - 4))
                seqOct[t][hs.row][hs.si] = o
                showOverlay("STEP OCT", o > 0 ? "+\(o)" : "\(o)")
            case 3:
                let n = min(75 * AppState.nudgeUnit, max(0, Int((nb / 100 * Double(75 * AppState.nudgeUnit)).rounded())))
                seqNudge[t][hs.row][hs.si] = n
                showOverlay("STEP NUDGE", n == 0 ? "OFF" : "+\(AppState.nudgeText(n))%")
            case 4:
                let c = min(9, max(0, Int((nb / 100 * 9).rounded())))
                seqStepCond[t][hs.row][hs.si] = c
                showOverlay("STEP COND", c == 0 ? "TRACK" : AppState.stepCondNames[c - 1])
            case 5:
                let g = min(AppState.stepGateMax, max(0, Int((nb / 100 * Double(AppState.stepGateMax)).rounded())))
                seqGate[t][hs.row][hs.si] = g
                showOverlay("STEP LEN", g == 0 ? "AUTO" : "\(g) STEPS")
            case 2:
                let newRow = 7 - min(7, max(0, Int((nb / 100 * 7).rounded())))
                if newRow != hs.row {
                    let wasOn = seqs[t][hs.row][hs.si]
                    let oct = seqOct[t][hs.row][hs.si]
                    let vel = seqVel[t][hs.row][hs.si]
                    let gate = seqGate[t][hs.row][hs.si]
                    let nudge = seqNudge[t][hs.row][hs.si]
                    let cond = seqStepCond[t][hs.row][hs.si]

                    seqs[t][hs.row][hs.si] = false
                    seqOct[t][hs.row][hs.si] = 0
                    seqVel[t][hs.row][hs.si] = 0.7
                    seqGate[t][hs.row][hs.si] = 0
                    seqNudge[t][hs.row][hs.si] = 0
                    seqStepCond[t][hs.row][hs.si] = 0
                    seqSemi[t][hs.row][hs.si] = 0

                    seqs[t][newRow][hs.si] = wasOn
                    seqOct[t][newRow][hs.si] = oct
                    seqVel[t][newRow][hs.si] = vel
                    seqGate[t][newRow][hs.si] = gate
                    seqNudge[t][newRow][hs.si] = nudge
                    seqStepCond[t][newRow][hs.si] = cond

                    if heldStep != nil {
                        heldStep = StepRef(row: newRow, si: hs.si)
                    } else {
                        latchedStep = StepRef(row: newRow, si: hs.si)
                    }
                    showOverlay("STEP NOTE", stepNoteName(newRow))
                    triggerHit(track: t, row: newRow, degree: 7 - newRow, oct: oct, vel: vel, isDrum: false)
                }
            default: break
            }
        }
    }

    /// Max gate length the p-lock LEN encoder dials (steps). Recording may store longer holds; the
    /// encoder just can't exceed this when hand-editing.
    static let stepGateMax = 16

    /// SHIFT + press a step in a drum row arms that whole lane for the encoders (§3.9).
    /// Pressing the armed lane again disarms it. The encoders then edit the lane's probabilities.
    func armDrumLane(_ row: Int) {
        armedDrumLane = (armedDrumLane == row) ? nil : row
        if let l = armedDrumLane {
            let nm = drumNames[l + drumSeqBank[track] * 8]
            showOverlay("\(nm) PROB", "ARMED")
        } else {
            showOverlay("DRUM LANE", "OFF")
        }
    }

    func selectDrumPad(track: Int, pad: Int) {
        selectedSamplePad[track] = pad
        if trackTypes[track] == "drum" {
            drumSeqBank[track] = pad / 8
            armedDrumLane = pad % 8
        }
    }

    func recordActiveNote(track: Int, pitchIndex: Int, oct: Int = 0, semi: Int = 0) {
        guard playing, recording, ptick >= 0 else { return }
        let cur = playCol[track]
        guard cur != -1 else { return }
        var target = cur
        if Date().timeIntervalSince(lastStepTime) * 1000 > stepMs / 2 {
            target = (cur + 1) % max(1, seqLength[track])
        }
        // Wrap (rather than clamp) so every played pad lands on a visible row.
        let rows = trackTypes[track] == "drum" ? AppState.laneRows : 8
        let pi = ((pitchIndex % rows) + rows) % rows
        seqs[track][pi][target] = true
        seqOct[track][pi][target] = oct
        seqVel[track][pi][target] = min(1, max(0.05, 0.7 * StrikeContext.scale))   // as hard as it was struck
        seqSemi[track][pi][target] = trackTypes[track] == "drum" ? 0 : semi
        seqGate[track][pi][target] = 0          // cleared here; finalizeRecordHold stamps the measured length
        beginRecordHold(track: track, step: target, isChord: false)
    }

    /// Record one redirected strum pluck onto melodic track `d`. The pitch becomes the grid note
    /// (row + octave) that plays it back — found by searching the track's own pitch mapping, so
    /// FOLLOW snap/transpose on the destination round-trips too. Where the pluck fell inside the
    /// step is kept as NUDGE, so a recorded strum replays as a roll rather than a block chord.
    /// Chord tones outside the current scale land on the nearest scale note (the grid is in-scale).
    private func recordStrumPluck(track d: Int, freq: Double) {
        guard playing, recording, ptick >= 0, trackTypes[d] == "melodic", freq > 0 else { return }
        let cur = playCol[d]
        guard cur != -1 else { return }
        let len = max(1, seqLength[d])
        // lastStepTime is the audible boundary of `cur`; negative = still in the tick lookahead
        // just before it, which rounds onto `cur` like any late-previous-step pluck.
        let frac = Date().timeIntervalSince(lastStepTime) / (stepMs / 1000.0)
        var target = cur, nudge = 0
        if frac >= 0.75 { target = (cur + 1) % len }            // past NUDGE range: next step, on grid
        else if frac > 0 { nudge = min(75 * AppState.nudgeUnit, Int((frac * 100 * Double(AppState.nudgeUnit)).rounded())) }

        let b = strumGridNote(track: d, freq: freq, step: target)
        seqs[d][b.row][target] = true
        seqOct[d][b.row][target] = b.oct
        seqGate[d][b.row][target] = 0                        // STRUM rings out; HOLD stamps on release
        seqNudge[d][b.row][target] = nudge
        seqSemi[d][b.row][target] = b.semi
        beginRecordHold(track: d, step: target, isChord: false, row: b.row)
    }

    /// The grid note (row + octave) on melodic track `d` whose playback is closest to `freq`.
    /// Rows 7…1 are degrees 0…6; row 0 (degree 7) is the root an octave up, used when the root
    /// row on `step` already holds a different octave.
    func strumGridNote(track d: Int, freq: Double, step: Int) -> (row: Int, oct: Int, semi: Int) {
        // First: is there a grid note that FOLLOW (as set on the destination) turns into exactly this pitch? Then the
        // step is a plain note and replays through FOLLOW as it did when recorded.
        func search(_ pitch: (Int, Int) -> Double) -> (row: Int, oct: Int, score: Double, err: Double) {
            var best = (row: 7, oct: 0, score: Double.infinity, err: Double.infinity)
            for degree in 0...7 {
                for oct in -4...4 {
                    let row = 7 - degree
                    let err = abs(1200 * log2(pitch(degree, oct) / freq))
                    let clash = seqs[d][row][step] && seqOct[d][row][step] != oct
                    let score = err + (clash ? 0.5 : 0) + (degree == 7 ? 0.25 : 0)
                    if score < best.score { best = (row, oct, score, err) }
                }
            }
            return best
        }
        let followed = search { self.noteFreqFollow(d, $0, $1) }
        if followed.err < 1 { return (followed.row, followed.oct, 0) }
        // Otherwise the pitch is outside what the grid (through FOLLOW) can say: record it EXACTLY — nearest plain grid
        // note plus an accidental (±2 st). Steps with an accidental bypass FOLLOW, so it replays as played.
        let plain = search { self.plainFreq($0, $1) }
        let base = plainFreq(7 - plain.row, plain.oct)
        let semi = max(-2, min(2, Int((12 * log2(freq / base)).rounded())))
        return (plain.row, plain.oct, semi)
    }

    /// Record a chord pad as the simultaneous scale degrees it sounds (root/3rd/5th),
    /// so playback re-fires them together as a chord.
    func recordChord(track: Int, degree: Int) {
        guard playing, recording else { return }
        for d in [degree, degree + 2, degree + 4] {
            recordActiveNote(track: track, pitchIndex: 7 - d)
        }
    }

    func setBPM(_ b: Int) {
        let clamped = max(40, min(250, b))
        if clamped != bpm { bpm = clamped; restartTimer(); pushFX() }   // push tempo to synced delay/LFO
    }

    // ---- synth param writes (from knobs) ----
    // MARK: - Synth voicing & drums

    func setSynth(track: Int, osc: Int, key: String, value: Double) {
        var o = osc == 0 ? tracks[track].osc1 : tracks[track].osc2
        switch key {
        case "waveform": o.waveform = value
        case "octave": o.octave = value
        case "filter": o.filter = value
        case "resonance": o.resonance = value
        default: break
        }
        if osc == 0 { tracks[track].osc1 = o } else { tracks[track].osc2 = o }
        if key == "filter" || key == "resonance" { pushTrackFilter(track) }
    }

    /// Is this parameter currently the live target of any LFO with depth?
    func isModTarget(_ targetId: String) -> Bool {
        for banks in [synthLFOs, fxLFOs] {
            for t in 0..<AppState.trackCount {
                for lfo in banks[t] where lfo.enabled && lfo.depth > 0 && lfo.targetId == targetId { return true }
            }
        }
        return false
    }

    // ---- LFO-aware resolve ----
    func moddedParam(_ targetId: String, _ base: Double) -> Double {
        var v = base
        let now = CACurrentMediaTime()
        func applyBank(_ banks: [[LFOConfig]]) {
            for t in 0..<AppState.trackCount {
                for lfo in banks[t] where lfo.enabled && lfo.depth > 0 && lfo.targetId == targetId {
                    v += lfoShape(lfo.waveform, now * lfoFrequency(lfo, bpm: bpm)) * (lfo.depth / 100) * 0.5 * 100
                }
            }
        }
        applyBank(synthLFOs); applyBank(fxLFOs)
        return max(0, min(100, v))
    }

    func resolveSynth(_ track: Int) -> (SubOscParams, SubOscParams) {
        let p = tracks[track]
        func m(_ osc: String, _ key: String, _ b: Double) -> Double {
            moddedParam("sound-\(track)-\(osc)-\(key)", b)
        }
        func build(_ o: OscParams, _ id: String) -> OscParams {
            var x = o
            x.waveform = m(id, "waveform", o.waveform); x.octave = m(id, "octave", o.octave)
            x.filter = m(id, "filter", o.filter); x.resonance = m(id, "resonance", o.resonance)
            // Touch-strip MOD: performance filter sweep toward fully open (reverts on release).
            if stripModValue[track] > 0 { x.filter += (100 - x.filter) * stripModValue[track] }
            x.attack = m(id, "attack", o.attack); x.decay = m(id, "decay", o.decay)
            x.sustain = m(id, "sustain", o.sustain); x.release = m(id, "release", o.release)
            return x
        }
        var s1 = SynthEngine.resolve(build(p.osc1, "osc1"), detune: 1.0)
        var s2 = SynthEngine.resolve(build(p.osc2, "osc2"), detune: 1.01)
        // FILT page: filter-env depth/time + velocity routing, track-wide onto both chains.
        let envOct = (moddedParam("sound-\(track)-filt-env", filtEnvAmt[track]) - 50) / 50 * 5
        let fOct = abs(envOct) < 0.1 ? 0 : envOct
        let dKnob = moddedParam("sound-\(track)-filt-dec", filtEnvDec[track])
        let fDec = dKnob < 2 ? -1.0 : 0.05 + dKnob / 100 * 3
        let vF = moddedParam("sound-\(track)-filt-velf", velFilt[track]) / 100
        let vA = moddedParam("sound-\(track)-filt-vela", velAmp[track]) / 100
        s1.fenvOct = fOct; s1.fenvDecay = fDec; s1.velToFilt = vF; s1.velToAmp = vA
        s2.fenvOct = fOct; s2.fenvDecay = fDec; s2.velToFilt = vF; s2.velToAmp = vA
        if trackEngine[track] == 0 && subVoice[track] == 1 {
            // SUB ANALOG voice: DRIVE / DETUNE are LFO/MAP-modulatable like the rest of the page.
            let dr = moddedParam("sound-\(track)-filt-drive", subDrive[track]) / 100
            let dt = moddedParam("sound-\(track)-filt-detune", subDetune[track]) / 100
            s1.voiceModel = 1; s1.drive = dr; s1.vcoDetune = dt
            s2.voiceModel = 1; s2.drive = dr; s2.vcoDetune = dt
        }
        applyWavetable(&s1, track: track, osc: 0)
        applyWavetable(&s2, track: track, osc: 1)
        applySampleToParams(&s1, track: track)
        applySampleToParams(&s2, track: track)
        return (s1, s2)
    }

    private func applySampleToParams(_ s: inout SubOscParams, track: Int) {
        guard trackEngine[track] == 2 else { return }
        guard let sample = sampleFor(trackSampleIds[track][0]) else { return }
        s.sampleBuffer = sample.buffer
        s.sampleRate = sample.sampleRate
        s.sampleRootMidi = sample.rootMidi
        s.sampleTrimStart = sample.trimStart
        s.sampleTrimEnd = sample.trimEnd
    }

    /// Stamp the per-osc wavetable engine state (type / table / modulatable scan) onto a SubOscParams.
    private func applyWavetable(_ s: inout SubOscParams, track: Int, osc: Int) {
        guard oscType[track][osc] == 1 else { return }
        let id = oscWavetable[track][osc]
        guard let wt = wavetableData(id) else { return }
        s.oscType = 1
        s.wt = wt
        let base = oscScanPos[track][osc] * 100
        s.scan = moddedParam("sound-\(track)-osc\(osc + 1)-scan", base) / 100   // 0…1, LFO/env modulatable
        // v12 sound-design params (track-wide, both oscs; all LFO/MAP modulatable)
        s.unison = moddedParam("sound-\(track)-wt-unison", oscUnison[track]) / 100
        let mo = (moddedParam("sound-\(track)-wt-motion", oscWtMotion[track]) - 50) / 50
        s.wtMotion = abs(mo) < 0.04 ? 0 : mo                                    // centre dead-zone = off
        let rk = moddedParam("sound-\(track)-wt-mrate", oscWtMotionRate[track])
        s.wtMotionHz = wtMotionHz(rk, voice: wtVoice[track])
        // WAVE voice (FLOW): the new bank + its scan contour / velocity / character. Chain B no longer sits a fixed
        // +17 ¢ above A (the UNISON knob does detuning), so the OSC 1 ↔ OSC 2 MORPH is a true table blend.
        if wtVoice[track] == 1, let bank = waveBank(id) {
            s.voiceModel = 2; s.wb = bank; s.detune = 1.0
            s.wvMotionRatio = wtMotionRatio(rk, voice: 1)
            let se = (moddedParam("sound-\(track)-wt-scanenv", wvScanEnv[track]) - 50) / 50
            s.wvScanEnv = abs(se) < 0.04 ? 0 : se
            s.wvVelScan = wvVelScan[track] / 100
            s.wvCharacter = moddedParam("sound-\(track)-wt-char", wvCharacter[track]) / 100
        }
    }

    /// Live WAVE parameters (scan, unison, motion, contour, character) to the notes already sounding on this track —
    /// knob, strip and LFO moves are heard on held notes; the voice smooths them.
    func pushTrackWave(_ t: Int) {
        guard t >= 0, t < AppState.trackCount, trackEngine[t] == 1, wtVoice[t] == 1 else { return }
        let (p1, p2) = resolveSynth(t)
        SynthEngine.shared.setTrackWave(track: t, a: WaveLive(p1), b: WaveLive(p2))
    }
    private static let waveLFOTargets = ["osc1-scan", "osc2-scan", "wt-unison", "wt-motion", "wt-mrate", "wt-scanenv", "wt-char"]
    private var waveLiveTimer: DispatchSourceTimer?
    /// 60 Hz: LFOs that target a WAVE parameter are evaluated at note-on only by `resolveSynth`; this keeps them moving on
    /// held notes. Only tracks with such an LFO do any work.
    func startWaveLiveTimer() {
        guard waveLiveTimer == nil else { return }
        let tm = DispatchSource.makeTimerSource(queue: .main)
        tm.schedule(deadline: .now() + 0.2, repeating: .milliseconds(16), leeway: .milliseconds(3))
        tm.setEventHandler { [weak self] in
            guard let self = self else { return }
            for t in 0..<AppState.trackCount where self.trackEngine[t] == 1 && self.wtVoice[t] == 1 {
                if AppState.waveLFOTargets.contains(where: { self.isModTarget("sound-\(t)-\($0)") }) { self.pushTrackWave(t) }
            }
        }
        tm.resume()
        waveLiveTimer = tm
    }

    // ---- drums ----
    func playDrum(_ pad: Int, _ track: Int, _ rawLevel: Double = 0.85) {
        if muted[track] { return }
        let level = schedSample == 0 ? min(1, rawLevel * StrikeContext.scale) : rawLevel   // pad strike
        
        // No white-targeted lanes = fills/FX apply everywhere (instead of silently doing nothing)
        let anyTarget = drumFxTarget[track].contains(true)
        let isTargeted = anyTarget ? drumFxTarget[track][pad % 8] : true
        if isTriggeringFill && !isTargeted {
            return
        }

        if trackSampleIds[track][pad] != nil {
            // Sample drums ride the engine's own one-shot player: scheduled on the sample grid like
            // the synth kit (the AudioKit sampler could only start on the next render buffer after a
            // main-thread timer — sample kits played looser than synth kits).
            triggerSampleDrum(track: track, slot: pad, level: level, isTargeted: isTargeted)
            return
        }
        let r = drumParams[track][pad]
        func m(_ k: String, _ b: Double) -> Double { moddedParam("sound-\(track)-drum\(pad)-\(k)", b) }
        var rr = r
        rr.pitch = m("pitch", r.pitch); rr.decay = m("decay", r.decay)
        rr.punch = m("punch", r.punch); rr.noise = m("noise", r.noise)
        // Touch-strip MOD: performance pitch riser while the strip is held.
        if stripModValue[track] > 0 { rr.pitch = min(100.0, rr.pitch + stripModValue[track] * 40.0) }
        
        // SPIRAL DN (6) / SPIRAL UP (7): each successive hit pitches further while held
        if let fx = activePerfFx, activePerfFxTrack == track, isTargeted, fx == 6 || fx == 7 {
            perfFxHitCount += 1
            let amt = Double(min(perfFxHitCount, 14)) * 6.0
            rr.pitch = fx == 6 ? max(3.0, rr.pitch - amt) : min(100.0, rr.pitch + amt)
        }
        
        let p = DrumSynth.resolve(rr)
        let buf = DrumSynth.render(dt: pad, p: p, sr: SynthEngine.shared.currentSampleRate)
        
        // Apply buffer-level performance FX (Mute, Gate/Decay, LPF, HPF, Crush, Stutter)
        var processedBuf = buf
        if let fx = activePerfFx, activePerfFxTrack == track, isTargeted {
            processedBuf = applyBufferPerformanceFx(buf: buf, fx: fx)
        }
        
        if !processedBuf.isEmpty {
            SynthEngine.shared.playDrum(buffer: processedBuf, level: level, track: track,
                                        atSample: schedSample, pan: notePan(track))
        }
    }

    private func onePoleLP(_ buf: [Float], cutoff: Float, sr: Float) -> [Float] {
        let rc = 1.0 / (2.0 * Float.pi * cutoff)
        let dt = 1.0 / sr
        let alpha = dt / (rc + dt)
        var out = [Float](repeating: 0, count: buf.count)
        var prev: Float = 0.0
        for i in 0..<buf.count { prev += alpha * (buf[i] - prev); out[i] = prev }
        return out
    }

    private func onePoleHP(_ buf: [Float], cutoff: Float, sr: Float) -> [Float] {
        let rc = 1.0 / (2.0 * Float.pi * cutoff)
        let dt = 1.0 / sr
        let alpha = rc / (rc + dt)
        var out = [Float](repeating: 0, count: buf.count)
        var prevX: Float = 0.0, prevY: Float = 0.0
        for i in 0..<buf.count {
            let x = buf[i]
            prevY = alpha * (prevY + x - prevX)
            prevX = x
            out[i] = prevY
        }
        return out
    }

    private func applyBufferPerformanceFx(buf: [Float], fx: Int, sampleRate: Double? = nil) -> [Float] {
        guard !buf.isEmpty else { return buf }
        let sr = Float(sampleRate ?? SynthEngine.shared.currentSampleRate)   // the buffer's own rate
        let held = Date().timeIntervalSince(perfFxStart)
        let sweep = Float(min(1.0, held / (stepMs / 1000.0 * 32.0)))   // 0…1 over 2 bars of hold
        let spb16 = max(64, Int(Float(stepMs) / 1000.0 * sr))          // samples per 16th at current BPM
        switch fx {
        case 0: // MUTE
            return []
        case 1: // TRANCE GATE — 1/16-synced 50% chop with a declick ramp
            var out = buf
            let open = spb16 / 2
            let ramp = min(64, open)
            for i in 0..<out.count {
                let ph = i % spb16
                if ph >= open { out[i] = 0 }
                else if ph >= open - ramp { out[i] *= Float(open - ph) / Float(ramp) }
            }
            return out
        case 2: // FILTER FALL — cutoff sweeps 6k → 150Hz the longer it's held
            return onePoleLP(buf, cutoff: 6000 * pow(150 / 6000, sweep), sr: sr)
        case 3: // RISER — HPF climbs 150Hz → 5k while held
            return onePoleHP(buf, cutoff: 150 * pow(5000 / 150, sweep), sr: sr)
        case 4: // CRUSH — degrades 8→2 bits and 1×→8× downsampling over the hold
            let step = pow(2.0, 8 - 6 * sweep)
            let down = max(1, Int((1 + 7 * sweep).rounded()))
            var out = [Float](repeating: 0, count: buf.count)
            for i in 0..<buf.count {
                out[i] = round(buf[(i / down) * down] * step) / step
            }
            return out
        case 5: // STUTTER — micro-loop one 1/32 at the current tempo
            let period = max(64, spb16 / 2)
            var out = [Float](repeating: 0, count: buf.count)
            for i in 0..<buf.count { out[i] = buf[i % period] }
            return out
        default:
            return buf
        }
    }

    // ---- chords / harp ----
    // MARK: - Chords, suggestions & progression

    func chordFreqsIn(_ root: Int, _ scale: String, _ degree: Int, _ oct: Int, applyMods: Bool) -> [Double] {
        func f(_ d: Int) -> Double { Theory.freq(root: root, scale: scale, degree: d, octaveShift: oct) }
        var fr = [f(degree), f(degree + 2), f(degree + 4)]
        if applyMods {
            switch activeMod {
            case "7th": fr.append(f(degree + 6))
            case "maj7": fr.append(f(degree) * pow(2.0, 11.0 / 12.0))   // a true major 7th above the root
            case "add9": fr.append(f(degree + 8))
            case "sus4": fr[1] = f(degree) * pow(2.0, 5.0 / 12.0)      // a perfect fourth above the root (never the scale's tritone fourth)
            default: break
            }
        }
        return fr
    }

    /// `sound: false` updates the strip's chord state (lastChordFreqs / currentChordPCs) without
    /// triggering any notes — the PAD SELECT mode, where the touch-strip strum makes the sound.
    private func voiceChord(_ fr: [Double], _ track: Int, ref: ChordRef?, sound: Bool = true) {
        lastChordFreqs = fr
        registerChord(source: AppState.livePadSource, ref: ref, freqs: fr)           // a live pad: FOLLOW hears it until the next sequenced chord
        guard sound else { return }
        let (p1, p2) = resolveSynth(track)
        for (i, f) in fr.enumerated() {
            playPitched(track: track, freq: f, level: i == 0 ? 0.7 : 0.5, p1: p1, p2: p2)
        }
    }

    func playFoundationChord(root: Int, scale: String, degree: Int, fRow: Int, track: Int, oct: Int) {
        lastPlayedChords[fRow] = ChordMemory(scale: scale, root: root, degree: degree)
        let ref = ChordRef(root: root, scale: scale, degree: degree, variation: activeMod, label: romanLabel(scale, degree))
        voiceChord(chordFreqsIn(root, scale, degree, oct, applyMods: true), track, ref: ref)
    }

    func playSuggestedChord(root: Int, scale: String, degree: Int, track: Int, oct: Int) {
        let ref = ChordRef(root: root, scale: scale, degree: degree, variation: nil, label: romanLabel(scale, degree))
        voiceChord(chordFreqsIn(root, scale, degree, oct, applyMods: false), track, ref: ref)
    }

    // related scales + next-chord suggestions (ported from prototype)
    static func relatedScales(_ base: String) -> [(scale: String, rootOffset: Int)] {
        switch base {
        case "Major": return [("Minor", 0), ("Major", 8), ("Mixolydian", 10)]
        case "Minor": return [("Major", 0), ("Minor", 5), ("Major", 8)]
        case "Dorian": return [("Minor", 0), ("Major", 3), ("Mixolydian", 5)]
        case "Phrygian": return [("Minor", 0), ("Major", 8), ("Major", 1)]
        case "Lydian": return [("Major", 0), ("Minor", 11), ("Mixolydian", 7)]
        case "Mixolydian": return [("Major", 0), ("Minor", 0), ("Major", 10)]
        default: return [("Minor", 0), ("Major", 8), ("Mixolydian", 10)]
        }
    }

    // ======================================================
    //  Chord Mode v2 — discovery climb, holder, export
    // ======================================================

    /// Scale identity for a discovery row. Row 0 is always the live global key.
    func effectiveLockedRow(_ k: Int) -> LockedScale? {
        if k == 0 { return LockedScale(root: root, scale: scale) }
        return (k >= 0 && k < lockedScaleRows.count) ? lockedScaleRows[k] : nil
    }

    private func romanLabel(_ scale: String, _ degree: Int) -> String {
        return romanNumeral(scale: scale, degree: degree)
    }

    func activeOrTonicChord() -> ChordRef {
        if let ref = selectedDiscoveryChord { return ref }
        let label = romanLabel(scale, 0)
        return ChordRef(root: root, scale: scale, degree: 0, variation: activeMod, label: label)
    }

    /// The holder is now the progression itself, so there is nothing to copy — this only keeps a
    /// chord track's progression a full 64 steps (older saves could be shorter).
    func syncChordTrackProgressionStep(track: Int, step: Int) {
        guard track >= 0, track < AppState.trackCount, step >= 0, step < 64 else { return }
        if chordTrackProgression[track] == nil {
            chordTrackProgression[track] = Array(repeating: nil, count: 64)
        } else if var prog = chordTrackProgression[track], prog.count < 64 {
            prog += Array(repeating: nil, count: 64 - prog.count)
            chordTrackProgression[track] = prog
        }
    }

    func recordActiveChord(track: Int, ref: ChordRef) {
        guard playing, recording, ptick >= 0 else { return }
        let cur = playCol[track]
        guard cur != -1 else { return }
        var target = cur
        if Date().timeIntervalSince(lastStepTime) * 1000 > stepMs / 2 {
            target = (cur + 1) % max(1, seqLength[track])
        }
        
        if target < 64 {
            progressionHolder[target] = ref
        }
        
        if chordTrackProgression[track] == nil {
            chordTrackProgression[track] = Array(repeating: nil, count: 64)
        } else if var prog = chordTrackProgression[track] {
            if prog.count < 64 {
                prog += Array(repeating: nil, count: 64 - prog.count)
                chordTrackProgression[track] = prog
            }
        }
        chordTrackProgression[track]?[target] = ref
        beginRecordHold(track: track, step: target, isChord: true)

        showOverlay("REC CHORD", ref.label.uppercased())
    }

    func recordStepInputChord(track: Int, ref: ChordRef) {
        let stepIndex = seqCursor[track]
        
        if stepIndex < 64 {
            progressionHolder[stepIndex] = ref
        }
        
        if chordTrackProgression[track] == nil {
            chordTrackProgression[track] = Array(repeating: nil, count: 64)
        } else if var prog = chordTrackProgression[track] {
            if prog.count < 64 {
                prog += Array(repeating: nil, count: 64 - prog.count)
                chordTrackProgression[track] = prog
            }
        }
        chordTrackProgression[track]?[stepIndex] = ref
        
        seqCursor[track] = (stepIndex + 1) % max(1, seqLength[track])
        showOverlay("S-REC CHORD", "STEP \(stepIndex + 1): \(ref.label.uppercased())")
    }

    // ---- chord playback character (sequencer path) ----

    func releaseChordGate(_ t: Int) {
        guard chordGateIds[t] != 0 else { return }
        let gid = chordGateIds[t]; chordGateIds[t] = 0
        if schedSample > 0 {
            // Sequenced chord swap: the old chord releases at the same boundary the new one
            // starts on — no lookahead-sized gap in a sustained progression.
            finalizeRecordHold(gid)
            SynthEngine.shared.noteOff(gateId: gid, atSample: schedSample)
            midiReleaseGate(gid, atSample: schedSample)
        } else {
            releaseGate(gid)
        }
    }
    func releaseAllChordGates() { for t in 0..<AppState.trackCount { releaseChordGate(t) } }

    /// Sequencer-path chord voicing: applies SMOOTH voice-leading, the STRUM roll, and
    /// GATE: HOLD sustain. Live pads/auditions keep voiceChordRef (plain, immediate), and
    /// unlike voiceChordRef this never re-records — the sequencer must not echo into itself.
    func voiceChordRefPlayback(_ ref: ChordRef, track t: Int, step: Int = 0) {
        var fr = chordFreqsFor(ref, octaveShift: padOctave[t])
        // An explicit voicing instruction (inversion / bass note) outranks automatic smoothing: it is played as chosen,
        // and the next smoothed chord is led FROM it.
        let explicitVoicing = ref.variation == "Inv1" || ref.variation == "Inv2" || ref.variation == "Bass"
        if chordVoiceLead[t], !explicitVoicing, !lastVoicedFreqs[t].isEmpty {
            fr = voiceLead(fr, toward: lastVoicedFreqs[t])
        } else {
            fr = fr.sorted()
        }
        lastVoicedFreqs[t] = fr
        lastChordFreqs = fr
        registerChord(source: t, ref: ref, freqs: fr)

        chordVoiceToken[t] &+= 1
        releaseChordGate(t)
        // Arp on: the voiced chord becomes the pool (voice-leading and all) for its hold
        // length — block/strum playback is replaced by the arp clock dealing the notes.
        if arpCaptures(t) {
            arpSetChord(t: t, freqs: fr, hold: ref.hold > 0 ? ref.hold
                                              : (chordSustain[t] ? -2 : 1))
            return
        }
        var gid = 0
        if ref.hold > 0 {
            // Per-step gate length: hold this chord for `ref.hold` steps, then release — regardless
            // of the track's STAB/HOLD toggle. The audio note-off lands sample-exactly; the
            // wall-clock callback does bookkeeping + MIDI, guarded so a newer chord's gate wins.
            gid = nextGateId(); chordGateIds[t] = gid
            let releaseGid = gid
            SynthEngine.shared.noteOff(gateId: gid,
                                       atSample: schedBase + Int64(Double(ref.hold) * samplesPerStep))
            let holdSec = Double(ref.hold) * stepMs / 1000.0
            DispatchQueue.main.asyncAfter(deadline: .now() + holdSec) { [weak self] in
                guard let self, self.chordGateIds[t] == releaseGid else { return }
                self.releaseChordGate(t)
            }
        } else if chordSustain[t] {
            gid = nextGateId(); chordGateIds[t] = gid
        }

        let (p1, p2) = resolveSynth(t)
        // The strum roll rides the SAMPLE clock like every other sub-step offset: each note is scheduled at its exact sample, the ±10 %
        // humanisation is seeded (DICE), and the roll can never run past the next step (so a stale roll cannot overlap the next chord).
        let rollSec = min(Double(chordStrum[t]) / 100.0 * 0.12, stepMs / 1000.0 * 0.9)
        var rng = stepRNG(t, row: 120, step: step, salt: 0x57A0_0000_C0DE_0001)
        for (i, f) in fr.enumerated() {
            let level = i == 0 ? 0.7 : 0.5           // lowest note leads (bass emphasis)
            let delay = (fr.count > 1 && rollSec > 0)
                ? rollSec * Double(i) / Double(fr.count - 1) : 0
            if delay < 0.002 {
                if gid != 0 { withGate(gid) { playPitched(track: t, freq: f, level: level, p1: p1, p2: p2) } }
                else { playPitched(track: t, freq: f, level: level, p1: p1, p2: p2) }
            } else {
                let humanized = delay * Double.random(in: 0.9...1.1, using: &rng)
                withSchedule(schedOffset(humanized)) {
                    if gid != 0 { withGate(gid) { playPitched(track: t, freq: f, level: level, p1: p1, p2: p2) } }
                    else { playPitched(track: t, freq: f, level: level, p1: p1, p2: p2) }
                }
            }
        }
    }

    /// SMOOTH voice-leading: try every inversion of `base` across neighbouring octaves and pick
    /// the voicing whose notes move least (in semitones) from the previous voicing, with a small
    /// pull back toward the root-position register so progressions don't drift off the keyboard.
    private func voiceLead(_ base: [Double], toward prev: [Double]) -> [Double] {
        let sorted = base.sorted()
        guard sorted.count > 1, let baseLow = sorted.first, baseLow > 0 else { return sorted }
        var best = sorted
        var bestCost = Double.infinity
        for inv in 0..<sorted.count {
            var cand = sorted
            for i in 0..<inv { cand[i] *= 2 }
            for octShift in [0.5, 1.0, 2.0] {
                let c = cand.map { $0 * octShift }.sorted()
                var cost = 0.0
                for f in c {
                    cost += prev.map { abs(12 * log2(f / $0)) }.min() ?? 0
                }
                cost += abs(12 * log2(c[0] / baseLow)) * 0.25   // register anchor
                if cost < bestCost { bestCost = cost; best = c }
            }
        }
        return best
    }

    /// Voice a chord reference (applies its variation), updating strum + Follow state for free.
    func voiceChordRef(_ ref: ChordRef, track t: Int) {
        // PAD SELECT (chord tracks): the tap only arms the chord for the strip — it makes no sound.
        let silent = trackTypes[t] == "chord" && chordPadSilent[t]
        voiceChord(chordFreqsFor(ref, octaveShift: padOctave[t]), t, ref: ref, sound: !silent)

        if trackTypes[t] == "chord" {
            if playing, recording, ptick >= 0 {
                recordActiveChord(track: t, ref: ref)
            } else if stepRecordActive[t] {
                recordStepInputChord(track: t, ref: ref)
            }
        }
    }

    /// Triad (+ variation) frequencies for a chord reference.
    func chordFreqsFor(_ ref: ChordRef, octaveShift: Int = 0) -> [Double] {
        func f(_ d: Int) -> Double { Theory.freq(root: ref.root, scale: ref.scale, degree: d, octaveShift: octaveShift) }
        var fr = [f(ref.degree), f(ref.degree + 2), f(ref.degree + 4)]
        switch ref.variation {
        case "7th":         fr.append(f(ref.degree + 6))                  // the scale's own 7th
        case "maj7":        fr.append(f(ref.degree) * pow(2.0, 11.0 / 12.0))   // a true major 7th (was == 7th)
        case "add9":        fr.append(f(ref.degree + 8))
        case "sus4":        fr[1] = f(ref.degree) * pow(2.0, 5.0 / 12.0)   // perfect fourth above the root
        case "Inv1":        fr[0] *= 2                       // root up an octave
        case "Inv2":        fr[0] *= 2; fr[1] *= 2           // root + third up
        case "Ext":         fr.append(f(ref.degree + 6)); fr.append(f(ref.degree + 8))   // 7 + 9
        case "Bass":        fr.insert(f(ref.degree - 7), at: 0)                           // low root octave
        default: break
        }
        return fr
    }

    private func makeRef(row k: Int, degree c: Int) -> ChordRef? {
        guard let ls = effectiveLockedRow(k) else { return nil }
        return ChordRef(root: ls.root, scale: ls.scale, degree: c,
                        variation: activeMod, label: romanLabel(ls.scale, c))
    }

    /// Tap a chord on a locked scale row: audition + arm for placement only.
    /// v2 (Phase 5): locked rows are permanent. A normal tap NEVER recomputes or clears any
    /// row above it. The climb extends only from the frontier — suggestions refresh for the row
    /// directly above ONLY when that row is not yet locked. (Full reset = SHIFT-tap row 0.)
    func auditionLockedChord(row k: Int, degree c: Int) {
        guard let ref = makeRef(row: k, degree: c) else { return }
        selectedDiscoveryChord = ref
        chordAnchorRow = k; chordAnchorDegree = c
        noteChordWalked(ref)
        voiceChordRef(ref, track: track)
        if k + 1 <= 5 && lockedScaleRows[k + 1] == nil {
            suggestionRow = computeSuggestions(from: ref)
            suggestionZone = k + 1
        }
    }

    /// SHIFT-tap the bottom row (row 0) — the only reset. Clears every locked row, rebuilds
    /// row 0 from the global scale, and restarts the climb.
    func resetChordClimb() {
        for j in 1..<lockedScaleRows.count { lockedScaleRows[j] = nil }
        // The progression holder is authorship and is deliberately left intact across a reset.
        let ref = ChordRef(root: root, scale: scale, degree: 0,
                           variation: activeMod, label: romanLabel(scale, 0))
        selectedDiscoveryChord = ref
        chordAnchorRow = 0; chordAnchorDegree = 0
        chordHistory = [ref]
        suggestionRow = computeSuggestions(from: ref)
        suggestionZone = 1
        voiceChordRef(ref, track: track)
        showOverlay("CHORD RESET", "ROW 0 REBUILT")
    }

    /// Highest locked climb row (1…5), or nil when only the tonic row exists.
    var topLockedRow: Int? {
        (1..<lockedScaleRows.count).reversed().first(where: { lockedScaleRows[$0] != nil })
    }
    func isTopLockedRow(_ r: Int) -> Bool { topLockedRow == r }

    /// SHIFT-tap the topmost locked row: step the climb back one level — unlock just that row,
    /// re-anchor on the tonic of the row below, and reopen the unlocked row as the suggestion
    /// zone. (SHIFT-tap row 0 remains the only full reset.)
    func unlockTopRow() {
        guard let top = topLockedRow else { return }
        lockedScaleRows[top] = nil
        let below = effectiveLockedRow(top - 1) ?? LockedScale(root: root, scale: scale)
        let anchor = ChordRef(root: below.root, scale: below.scale, degree: 0,
                              variation: activeMod, label: romanLabel(below.scale, 0))
        selectedDiscoveryChord = anchor
        chordAnchorRow = top - 1; chordAnchorDegree = 0
        chordHistory = [anchor]
        suggestionRow = computeSuggestions(from: anchor)
        suggestionZone = top
        voiceChordRef(anchor, track: track)
        showOverlay("STEP BACK", "ROW \(top) OPEN")
    }

    private func suggestionRef(_ s: SuggestedChord) -> ChordRef {
        let r = s.root ?? selectedDiscoveryChord?.root ?? root
        return ChordRef(root: r, scale: s.scale, degree: s.degree, variation: activeMod, label: s.label)
    }

    /// Tap (audition) a suggestion — preview without committing. The display names the
    /// destination key so committing a modulation is never a leap of faith.
    func auditionSuggestion(_ i: Int) {
        guard i < suggestionRow.count else { return }
        let sug = suggestionRow[i]
        let ref = suggestionRef(sug)
        selectedDiscoveryChord = ref
        chordAnchorRow = suggestionZone; chordAnchorDegree = -1
        noteChordWalked(ref)
        voiceChordRef(ref, track: track)
        showOverlay(sug.label.uppercased(), "→ \(bestFitHomeLabel(sug))")
    }

    /// SHIFT+tap a suggestion — lock the row to the best-fit home key, fill its 7 chords,
    /// anchor on the new I, and open the row above as the next suggestion zone.
    func commitSuggestion(_ i: Int) {
        guard i < suggestionRow.count, suggestionZone >= 1, suggestionZone <= 5 else { return }
        let (newRoot, newScale) = bestFitHome(suggestionRow[i])
        let zone = suggestionZone
        lockedScaleRows[zone] = LockedScale(root: newRoot, scale: newScale)
        let anchor = ChordRef(root: newRoot, scale: newScale, degree: 0,
                              variation: activeMod, label: romanLabel(newScale, 0))
        selectedDiscoveryChord = anchor
        chordAnchorRow = zone; chordAnchorDegree = 0
        noteChordWalked(anchor)
        voiceChordRef(anchor, track: track)
        if zone + 1 <= 5 {
            suggestionRow = computeSuggestions(from: anchor)
            suggestionZone = zone + 1
        } else { suggestionRow = []; suggestionZone = -1 }
        showOverlay("LOCKED", "\(Theory.keys[newRoot]) \(newScale.uppercased())")
    }

    /// Pitch class of a scale degree's root.
    private func pcOfDegree(root r: Int, scale: String, degree: Int) -> Int {
        let f = Theory.freq(root: r, scale: scale, degree: degree)
        let m = Int((69 + 12 * log2(f / 440)).rounded())
        return ((m % 12) + 12) % 12
    }

    /// The chords the player has walked through, newest last (session only).
    func noteChordWalked(_ ref: ChordRef) {
        chordHistory.append(ref)
        if chordHistory.count > 8 { chordHistory.removeFirst(chordHistory.count - 8) }
    }

    private func senseChord(_ ref: ChordRef, frameRoot: Int) -> ChordSense.Chord {
        let pc = pcOfDegree(root: ref.root, scale: ref.scale, degree: ref.degree)
        return ChordSense.Chord(pc - frameRoot, ChordSense.triadQuality(scale: ref.scale, degree: ref.degree))
    }

    /// The key (root, scale) the current suggestion row grows out of.
    private func suggestionFrame() -> (root: Int, scale: String) {
        if suggestionZone >= 1, let ls = effectiveLockedRow(suggestionZone - 1) { return (ls.root, ls.scale) }
        return (root, scale)
    }

    /// Suggestion engine (see `ChordSense`): seven different, connected chords from the anchor chord, its key and the
    /// path the player has walked. Deterministic; the order runs from familiar (left) to adventurous (right).
    func computeSuggestions(from ref: ChordRef) -> [SuggestedChord] {
        let frameRoot = ref.root, frameScale = ref.scale
        var hist = chordHistory.map { senseChord($0, frameRoot: frameRoot) }
        let cur = senseChord(ref, frameRoot: frameRoot)
        if hist.last != cur { hist.append(cur) }
        let picks = ChordSense.suggest(scale: frameScale, history: hist)
        return picks.map { suggestedChord($0.chord, frameRoot: frameRoot, frameScale: frameScale) }
    }

    /// A tonic-relative chord as something the climb can voice: a (scale, degree) of the frame's own root wherever one
    /// exists, otherwise an explicit chord rooted on its own pitch.
    private func suggestedChord(_ c: ChordSense.Chord, frameRoot: Int, frameScale: String) -> SuggestedChord {
        let label = ChordSense.label(c, scale: frameScale)
        for sc in [frameScale] + ["Major", "Minor", "Dorian", "Phrygian", "Lydian", "Mixolydian"] {
            let iv = Theory.scales[sc]!
            for d in 0..<7 where iv[d] == c.pc && ChordSense.triadQuality(scale: sc, degree: d) == c.q {
                return SuggestedChord(scale: sc, degree: d, label: label)
            }
        }
        switch c.q {
        case .maj: return SuggestedChord(scale: "Major", degree: 0, label: label, root: (frameRoot + c.pc) % 12)
        case .min: return SuggestedChord(scale: "Minor", degree: 0, label: label, root: (frameRoot + c.pc) % 12)
        case .dim: return SuggestedChord(scale: "Minor", degree: 1, label: label, root: ((frameRoot + c.pc - 2) % 12 + 12) % 12)
        }
    }

    /// Destination key if a suggestion were committed — the key in which it is the I. A chord inside the collection the
    /// harmony is living in keeps that collection (C major + Dm → D Dorian: same notes, new home), so modes stay modes.
    func bestFitHome(_ s: SuggestedChord) -> (root: Int, scale: String) {
        let f = suggestionFrame()
        let abs = pcOfDegree(root: s.root ?? f.root, scale: s.scale, degree: s.degree)
        let chord = ChordSense.Chord(abs - f.root, ChordSense.triadQuality(scale: s.scale, degree: s.degree))
        let hist = chordHistory.map { senseChord($0, frameRoot: f.root) }
        let r = ChordSense.bestFrame(chord: chord, scale: f.scale, history: hist)
        return ((f.root + r.pc) % 12, r.scale)
    }

    func bestFitHomeLabel(_ s: SuggestedChord) -> String {
        let (r, sc) = bestFitHome(s); return "\(Theory.keys[r]) \(sc.prefix(3).uppercased())"
    }

    private func triadPCs(root r: Int, scale: String, degree: Int) -> Set<Int> {
        var set = Set<Int>()
        for d in [degree, degree + 2, degree + 4] {
            let f = Theory.freq(root: r, scale: scale, degree: d)
            let m = Int((69 + 12 * log2(f / 440)).rounded())
            set.insert(((m % 12) + 12) % 12)
        }
        return set
    }

    static func triadQuality(_ scale: String, _ degree: Int) -> String {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let n = iv.count
        func semi(_ d: Int) -> Int { iv[((d % n) + n) % n] + 12 * Int(floor(Double(d) / Double(n))) }
        let third = semi(degree + 2) - semi(degree)
        let fifth = semi(degree + 4) - semi(degree)
        if fifth == 6 { return "dim" }
        return third == 4 ? "maj" : "min"
    }

    // ---- progression holder ----
    func placeInHolder(_ step: Int) {
        guard step >= 0, step < 64, let ref = selectedDiscoveryChord else { return }
        progressionHolder[step] = ref
        syncChordTrackProgressionStep(track: track, step: step)
        showOverlay("HOLDER \(step + 1)", ref.label.isEmpty ? "SET" : ref.label.uppercased())
    }
    func auditionHolder(_ step: Int) {
        guard step >= 0, step < 64, let ref = progressionHolder[step] else { return }
        selectedDiscoveryChord = ref
        voiceChordRef(ref, track: track)
    }

    /// Resolve-home: audition + arm the global tonic (I), giving the progression a sense of return.
    func resolveHome() {
        let ref = ChordRef(root: root, scale: scale, degree: 0, variation: activeMod, label: romanLabel(scale, 0))
        selectedDiscoveryChord = ref
        chordAnchorRow = 0; chordAnchorDegree = 0
        voiceChordRef(ref, track: track)
        showOverlay("RESOLVE HOME", "\(Theory.keys[root]) \(scale.uppercased())")
    }

    /// Export the holder onto the chord track (overwrite; Follow not auto-enabled). The loop
    /// length follows the authored extent, rounded up to a whole 16-step page (min one page).
    /// FIT CHORD LOOP: set the chord track's loop to the authored extent, rounded up to a whole
    /// 16-step page (min one page). (Was "export holder → track"; the grid IS the track now.)
    func exportProgressionToSequencer() {
        guard let ct = holderTrack else { showOverlay("CHORD LOOP", "NO CHORD TRK"); return }
        syncChordTrackProgressionStep(track: ct, step: 0)
        let last = progressionHolder.lastIndex(where: { $0 != nil }) ?? 15
        seqLength[ct] = min(64, ((last / 16) + 1) * 16)
        showOverlay("CHORD LOOP", "T\(ct + 1) · \(seqLength[ct]) ST")
    }

    func playDrone(_ track: Int) {
        let (p1, p2) = resolveSynth(track)
        SynthEngine.shared.noteOn(freq: Theory.freq(root: root, scale: scale, degree: -7),
                                  track: track, level: 0.5, p1: p1, p2: p2)
    }

    func toggleMod(_ m: String) { activeMod = (activeMod == m) ? nil : m }

    /// Cycle the active chord variation through [none → the 8 variations → none].
    func cycleVariation() {
        let order: [String?] = [nil] + chordVariations.map { Optional($0) }
        let i = order.firstIndex(where: { $0 == activeMod }) ?? 0
        activeMod = order[(i + 1) % order.count]
        showOverlay("VARIATION", activeMod?.uppercased() ?? "NONE")
    }

    /// Harp pitch for strip zone `deg`, voiced in `octaveTrack`'s octave (defaults to the selected
    /// track). A redirected strum keeps the chord's shape but sits wherever the destination
    /// track's octave keys put it: equal octaves = the chord's own register.
    func harpFreq(_ deg: Int, octaveTrack: Int? = nil) -> Double {
        let ot = octaveTrack ?? track
        let nf = lastChordFreqs.count
        if nf == 0 { return Theory.freqFloat(root: root, scale: scale,
                                             degreeFloat: Double(deg), octaveShift: padOctave[ot]) }
        let octv = Int(floor(Double(deg) / Double(nf))) - 1 + (padOctave[ot] - padOctave[track])
        return lastChordFreqs[((deg % nf) + nf) % nf] * pow(2.0, Double(octv))
    }
    func harpPlay(_ deg: Int) {
        let dest = strumRedirect(track) ?? track
        let f = harpFreq(deg, octaveTrack: dest)
        let (p1, p2) = resolveSynth(dest)
        playPitched(track: dest, freq: f, level: 0.7, p1: p1, p2: p2)
        if dest != track { recordStrumPluck(track: dest, freq: f) }
    }

    /// Valid STRUM → choices for chord track `t`: SELF plus every other melodic track.
    func strumDestOptions(_ t: Int) -> [Int] {
        [-1] + (0..<AppState.trackCount).filter { $0 != t && trackTypes[$0] == "melodic" }
    }
    /// The track a chord track's strum is redirected to, or nil when it plays on itself. A
    /// destination that has since changed type quietly falls back to SELF.
    func strumRedirect(_ t: Int) -> Int? {
        guard trackTypes[t] == "chord" else { return nil }
        let d = strumDest[t]
        return (d >= 0 && d < AppState.trackCount && d != t && trackTypes[d] == "melodic") ? d : nil
    }

    // ---- touch strip: mode selection + MOD / SNAP / HOLD / ROLL behaviors ----
    // MARK: - Arpeggiator

    /// Arp is configured for this track (melodic/chord/MIDI OUT — and the granular synth,
    /// whose voice bank plays arp notes like any other engine; texture tracks never get here).
    func arpActive(_ t: Int) -> Bool {
        arpMode[t] > 0 && (trackTypes[t] == "melodic" || trackTypes[t] == "chord")
    }
    /// Notes should be captured into the pool instead of sounding (transport must be running —
    /// stopped pads play normally).
    private func arpCaptures(_ t: Int) -> Bool { arpActive(t) && (playing || isBouncing) }

    /// Sequencer melodic step enters the pool for its gate length (min 1 step).
    private func arpAddSequenced(t: Int, degree: Int, oct: Int, vel: Double, gateSteps: Int) {
        arpOrderSeq[t] += 1
        arpPool[t].append(ArpNote(degree: degree, oct: oct, vel: vel,
                                  expiry: max(1, gateSteps), order: arpOrderSeq[t]))
    }
    /// Live hold (pad / chord pad / MIDI in): pooled until its gate releases.
    private func arpAddLive(t: Int, freq: Double, vel: Double, gateId: Int) {
        arpOrderSeq[t] += 1
        arpPool[t].append(ArpNote(freq: freq, vel: vel, expiry: -1,
                                  gateId: gateId, order: arpOrderSeq[t]))
    }
    /// Chord playback: the voiced chord replaces any previous chord/step entries
    /// (live-held notes survive). hold: steps, or -2 = sustained until the next chord.
    private func arpSetChord(t: Int, freqs: [Double], hold: Int) {
        arpPool[t].removeAll { $0.gateId == 0 }
        for f in freqs {
            arpOrderSeq[t] += 1
            arpPool[t].append(ArpNote(freq: f, vel: 0.7, expiry: hold, order: arpOrderSeq[t]))
        }
    }
    private func arpReleaseGate(_ gid: Int) {
        guard gid != 0 else { return }
        for t in 0..<AppState.trackCount { arpPool[t].removeAll { $0.gateId == gid } }
    }
    func arpClear(_ t: Int) {
        arpPool[t].removeAll(); arpPhase[t] = 0; arpSlot[t] = 0; arpWalkPos[t] = 0
    }

    @inline(__always) private func arpFreq(_ n: ArpNote, _ t: Int) -> Double {
        if let d = n.degree { return noteFreqFollow(t, d, n.oct) }
        return n.freq
    }

    /// One step-window of arp clock for a track: age the pool, then schedule every hit whose
    /// slot lands inside this step, at exact sample offsets (swing pushes odd windows late,
    /// the same push the sequencer applies to its steps).
    private func arpTick(_ t: Int, curStep: Int) {
        // A pooled note of gate g is dealt for g step-windows: the window is played FIRST, then the pool ages. (It used to age before it
        // played, so gate g sounded for g−1 windows and an AUTO / 1-step note — or a STAB chord — never sounded at all.)
        defer {
            if !arpPool[t].isEmpty {
                for i in arpPool[t].indices where arpPool[t][i].expiry > 0 { arpPool[t][i].expiry -= 1 }
                arpPool[t].removeAll { $0.expiry == 0 }
            }
        }
        guard arpActive(t), !muted[t], !arpPool[t].isEmpty else {
            arpPhase[t] = 0; arpSlot[t] = 0        // fresh phrases restart on the downbeat slot
            return
        }

        let ride = stripRideValue[t]
        var division = AppState.arpRateSteps[min(max(0, arpRate[t]), AppState.arpRateSteps.count - 1)]
        if ride > 0.35 { division /= 2 }           // RIDE: the rate doubles…
        if ride > 0.80 { division /= 2 }           // …and doubles again near the top
        division = max(0.25, division)

        let swingSec = (seqSwing[t] > 0 && curStep % 2 == 1)
            ? stepMs / 1000.0 * Double(seqSwing[t]) / 100.0 * 0.5 : 0

        var phase = arpPhase[t]
        while phase < 1.0 {
            arpFireSlot(t, curStep: curStep, atOffset: phase * stepMs / 1000.0 + swingSec,
                        division: division, sub: Int((phase / division).rounded()))
            arpSlot[t] += 1
            phase += division
        }
        arpPhase[t] = phase - 1.0
    }

    /// Resolve one hit slot: euclid PULSE gate → seeded CHANCE → pick the pitch (mode walk or
    /// SCRUB finger) → SPICE substitution → ACCENT contour → fire a gated note.
    private func arpFireSlot(_ t: Int, curStep: Int, atOffset offSec: Double, division: Double,
                             sub: Int) {
        let slot = arpSlot[t]
        let ride = stripRideValue[t]
        let scrub = stripScrubPos[t]
        // Seed on (track, sub-slot, pattern step): the same "random" choices repeat every loop
        // (and re-roll on the DICE period), so generative reads as arrangement, not noise.
        var rng = stepRNG(t, row: min(7, max(0, sub)), step: curStep, salt: 0xA4B1_E55E_DA4B_0001)

        if scrub < 0 {                             // finger on the strip overrides all gating
            // PULSE: euclidean necklace over 16 slots — RIDE past half fills the holes back in.
            let pulse = moddedParam("arp-\(t)-pulse", arpPulse[t])
            let k16 = max(1, min(16, Int((pulse / 100 * 16).rounded())))
            if k16 < 16, ride < 0.5 {
                let s = slot % 16
                if ((s + 1) * k16) / 16 == (s * k16) / 16 { return }
            }
            let chance = min(100, moddedParam("arp-\(t)-chance", arpChance[t]) + ride * 100)
            if chance < 100, Double.random(in: 0..<100, using: &rng) >= chance { return }
        }

        // Pitch ladder: the pool sorted low→high (or in played order), spread across RANGE octaves.
        var notes = arpPool[t]
        guard !notes.isEmpty else { return }
        if arpMode[t] == 4 { notes.sort { $0.order < $1.order } }
        else { notes.sort { arpFreq($0, t) < arpFreq($1, t) } }
        let range = min(4, max(1, arpRange[t] + (ride > 0.6 ? 1 : 0)))
        let n = notes.count
        let total = n * range

        var idx: Int
        if scrub >= 0 {
            idx = min(total - 1, max(0, Int(scrub * Double(total))))
        } else {
            switch arpMode[t] {
            case 2: idx = total - 1 - (slot % total)                       // DOWN
            case 3:                                                        // UP-DN
                let period = max(1, 2 * total - 2)
                let j = slot % period
                idx = j < total ? j : period - j
            case 5:                                                        // PEDAL
                if total == 1 || slot % 2 == 0 { idx = 0 }
                else { idx = 1 + ((slot / 2) % (total - 1)) }
            case 6:                                                        // WALK
                arpWalkPos[t] += Double.random(in: 0..<1, using: &rng) < 0.5 ? -1 : 1
                if arpWalkPos[t] < 0 { arpWalkPos[t] = min(1, total - 1) }
                if arpWalkPos[t] >= total { arpWalkPos[t] = max(0, total - 2) }
                idx = arpWalkPos[t]
            case 7:                                                        // CONV (outside-in)
                let j = slot % total
                idx = (j % 2 == 0) ? j / 2 : total - 1 - j / 2
            case 8: idx = Int(Double.random(in: 0..<Double(total), using: &rng))   // RND
            default: idx = slot % total                                    // UP / PLAYED
            }
        }
        idx = min(total - 1, max(0, idx))

        // SPICE: scale-safe substitutions — octave jump, a fifth, or a neighbor tone.
        var spiceKind = 0
        if scrub < 0 {
            let spice = moddedParam("arp-\(t)-spice", arpSpice[t])
            if spice > 0, Double.random(in: 0..<100, using: &rng) < spice * 0.65 {
                spiceKind = 1 + Int(Double.random(in: 0..<3, using: &rng))
            }
        }

        let octLayer = idx / n
        let pick = notes[idx % n]
        var freq: Double
        if let deg = pick.degree {
            var d = deg
            if spiceKind == 2 { d += 4 }                                   // fifth, in scale
            if spiceKind == 3 { d += Bool.random(using: &rng) ? 1 : -1 }   // scale neighbor
            freq = noteFreqFollow(t, d, pick.oct)
        } else {
            freq = pick.freq
            if spiceKind == 2 { freq *= 1.5 }                              // harmonic fifth
            if spiceKind == 3 { freq = arpFreq(notes[(idx + 1) % n], t) }  // chord-tone neighbor
        }
        freq *= pow(2.0, Double(octLayer))
        if spiceKind == 1 { freq *= 2 }
        guard freq > 8, freq < 14000 else { return }

        // ACCENT: velocity contour in 4-slot groups — flows through VEL>FLT downstream.
        let accent = min(100, moddedParam("arp-\(t)-accent", arpAccent[t]) + ride * 40)
        var vel = pick.vel
        if accent > 0 {
            let contour: [Double] = [1.0, 0.55, 0.78, 0.55]
            vel *= (1 - accent / 100) + accent / 100 * contour[slot % 4]
        }
        vel = max(0.05, min(1.0, vel))

        // Fire gated at the slot's exact sample; the note-off lands gateFrac of an interval later
        // (same machinery as gated sequencer steps, so MIDI OUT gets paired offs on the grid).
        let gateFrac = max(0.05, moddedParam("arp-\(t)-gate", arpGate[t]) / 100 * 1.5)
        let sr = SynthEngine.shared.currentSampleRate
        let hitAt = schedOffset(offSec)
        let offAt = hitAt + Int64(max(0.01, gateFrac * division * stepMs / 1000.0) * sr)
        let gid = nextGateId()
        seqGateIds.append(gid)
        let (p1, p2) = resolveSynth(t)
        arpFiring = true
        withSchedule(hitAt) {
            withGate(gid) { playPitched(track: t, freq: freq, level: vel, p1: p1, p2: p2) }
        }
        arpFiring = false
        SynthEngine.shared.noteOff(gateId: gid, atSample: offAt)
        let offDelay = max(0.01, Double(offAt - SynthEngine.shared.sampleTime()) / sr)
        DispatchQueue.main.asyncAfter(deadline: .now() + offDelay) { [weak self] in
            guard let self else { return }
            self.midiReleaseGate(gid, atSample: offAt)
            self.seqGateIds.removeAll { $0 == gid }
        }
        captureScope(t)
    }

    // ---- ARP strip modes (SCRUB grabs the ladder, RIDE stacks intensity; both revert) ----
    /// Switching track mid-gesture: end everything the strip was doing on the old track. Its
    /// release would otherwise run the NEW track's mode — leaving theremin drones, HOLD harp notes,
    /// a MOD filter sweep or an arp scrub/ride stuck on the track you left.
    func endStripGestures(on t: Int) {
        guard t >= 0, t < AppState.trackCount else { return }
        thereminStop()
        stripHarpRelease()
        stripRollEnd()
        if stripModValue[t] != 0 { stripModValue[t] = 0; pushTrackFilter(t) }
        stripScrubPos[t] = -1
        stripRideValue[t] = 0
    }

    func arpScrubMove(_ pos: Double) { stripScrubPos[track] = min(1, max(0, pos)) }
    func arpScrubEnd() { stripScrubPos[track] = -1 }
    func arpRideMove(_ pos: Double) { stripRideValue[track] = min(1, max(0, pos)) }
    func arpRideEnd() { stripRideValue[track] = 0 }

    // MARK: - Touch strip (theremin / harp / roll)

    func stripModeOptions(_ t: Int) -> [String] {
        // Arp-on tracks grow two performance modes: SCRUB (finger = the arp's playhead)
        // and RIDE (one-finger build: rate/holes/accents stack toward the top).
        let arp = arpActive(t) ? ["SCRUB", "RIDE"] : []
        switch trackTypes[t] {
        case "melodic": return (trackEngine[t] == 1 ? ["MOD", "GLIDE", "SNAP", "MORPH", "SCAN"]
                                                    : ["MOD", "GLIDE", "SNAP"]) + arp
        case "drum":    return ["MOD", "ROLL"]
        case "chord":   return (trackEngine[t] == 1 ? ["STRUM", "HOLD", "SCAN"]
                                                    : ["STRUM", "HOLD"]) + arp
        default:        return ["SCRUB"]
        }
    }
    func stripModeName(_ t: Int) -> String {
        let opts = stripModeOptions(t)
        return opts[min(max(0, stripMode[t]), opts.count - 1)]
    }

    /// MOD: the strip is a spring-loaded performance modulator — melodic tracks sweep the
    /// filter toward open, drum tracks pitch hits upward. Bottom = rest; reverts on release.
    func stripModMove(_ f: Double) { stripModValue[track] = min(1, max(0, 1 - f)); pushTrackFilter(track) }
    func stripModEnd() { stripModValue[track] = 0; pushTrackFilter(track) }

    /// SNAP: the theremin glide quantized to scale degrees (legato — same glide engine).
    private func snappedThereminFreq(_ frac: CGFloat) -> Double {
        let deg = ((1 - Double(frac)) * 20).rounded()
        return Theory.freqFloat(root: root, scale: scale, degreeFloat: deg, octaveShift: padOctave[track])
    }
    func thereminStartSnapped(_ frac: CGFloat) {
        let (p1, p2) = resolveSynth(track)
        SynthEngine.shared.startTheremin(freq: snappedThereminFreq(frac), track: track, p1: p1, p2: p2)
    }
    func thereminMoveSnapped(_ frac: CGFloat) {
        SynthEngine.shared.setTheremin(freq: snappedThereminFreq(frac))
    }

    /// Chord strip: STRUM plucks one-shot (as before); HOLD gates each pluck so the whole
    /// gliss rings until the finger lifts.
    func stripHarpPlay(_ deg: Int) {
        if trackTypes[track] == "chord", stripMode[track] == 1 {
            let g = nextGateId()
            stripHarpGates.append(g)
            withGate(g) { harpPlay(deg) }
        } else {
            harpPlay(deg)
        }
    }
    func stripHarpRelease() {
        for g in stripHarpGates { releaseGate(g) }
        stripHarpGates.removeAll()
    }

    /// ROLL: hardware note-repeat — retrigger the armed lane (else lane 1) at a subdivision
    /// picked by finger height: 1/8 at the bottom through 1/64 at the top.
    func stripRollMove(_ f: Double) {
        let divs: [Double] = [2.0, 1.0, 0.5, 0.25]      // × one grid step (a 16th)
        let idx = min(3, max(0, Int((1 - f) * 4)))
        guard idx != rollDivIdx else { return }
        rollDivIdx = idx
        rollTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        let us = Int(stepMs * 1000 * divs[idx])
        t.schedule(deadline: .now(), repeating: .microseconds(us))
        t.setEventHandler { [weak self] in
            guard let self, self.trackTypes[self.track] == "drum" else { return }
            let lane = self.armedDrumLane ?? 0
            self.playDrum(lane + self.drumSeqBank[self.track] * 8, self.track, 0.75)
        }
        t.resume()
        rollTimer = t
    }
    func stripRollEnd() { rollTimer?.cancel(); rollTimer = nil; rollDivIdx = -1 }

    // ---- theremin ----
    private func thereminFreq(_ frac: CGFloat) -> Double {
        // Continuous pitch along the scale — a true theremin glide (never snapped/stepped).
        let degF = (1 - Double(frac)) * 20
        return Theory.freqFloat(root: root, scale: scale, degreeFloat: degF, octaveShift: padOctave[track])
    }
    func thereminStart(_ frac: CGFloat) {
        let (p1, p2) = resolveSynth(track)
        SynthEngine.shared.startTheremin(freq: thereminFreq(frac), track: track, p1: p1, p2: p2)
    }
    func thereminMove(_ frac: CGFloat) { SynthEngine.shared.setTheremin(freq: thereminFreq(frac)) }
    func thereminStop() { SynthEngine.shared.stopTheremin() }

    // ---- FX + modulation controls ----
    func pushFX() {
        SynthEngine.shared.setFX(chains: fxChains, lfos: fxLFOs, bpm: bpm)
        pushFXMusic()
    }
    /// The project scale and root, for the delay family's scale-aware grain pitch (GRANULAR ▸ PITCH SCALE / ARP).
    func pushFXMusic() {
        var mask = 0
        for iv in Theory.scales[scale] ?? Theory.scales["Minor"] ?? [0, 2, 3, 5, 7, 8, 10] { mask |= 1 << (((iv % 12) + 12) % 12) }
        SynthEngine.shared.setFXMusic(scaleMask: mask, rootPC: root)
    }

    // ---- v6 granular push ----
    /// Resolve all eight tracks' grain configs (LFO-modulated, 0…100 → real units) and push them.
    /// Called on every param/scrub change and once per tick so LFOs animate the cloud at step rate.
    // MARK: - Granular & texture

    func pushGranular() {
        var cfgs = [GranularConfig](repeating: GranularConfig(), count: AppState.trackCount)
        for t in 0..<AppState.trackCount {
            var c = GranularConfig()
            // Require a real, large-enough source for "active". The audio thread re-checks its own
            // buffer length too (these can't stay perfectly in sync), but tightening it here keeps
            // the config honest for the common case. A LIVE source needs no sample at all.
            let src = sampleFor(trackSampleIds[t][0])
            let live = granSource[t] > 0 && granSource[t] - 1 != t
            let hasBuf = (src?.buffer.count ?? 0) >= 4
            c.active = trackEngine[t] == 3 && (hasBuf || live)
            if c.active {
                c.liveSource = live ? granSource[t] - 1 : -1
                c.frozen = live && granFrozen[t]
                func mv(_ key: String, _ base: Double) -> Double { moddedParam("grainer-\(t)-\(key)", base) }
                c.grainSize = (5 + mv("grainSize", granGrainSize[t]) / 100 * 495) / 1000   // 5…500 ms → s
                c.density   = 10 + mv("density", granDensity[t]) / 100 * 990               // 10…1000 Hz
                c.jitter    = mv("jitter", granJitter[t]) / 100                            // 0…1 async spawn
                c.width     = mv("width", granWidth[t]) / 100                              // 0…1 stereo scatter
                c.feedback  = mv("feedback", granFeedback[t]) / 100                        // 0…1 corruption
                c.pitchRand = mv("pitchRand", granPitchRand[t]) / 100 * 12                 // 0…12 semis / probability
                c.scatterMode = min(4, max(0, granScatter[t]))
                if c.scatterMode == 4 { c.keyIvals = keyScatterIntervals }
                c.spray     = mv("spray", granSpray[t]) / 100 * 0.5                        // 0…0.5 of buffer
                c.window    = mv("window", granWindow[t]) / 100                            // swell…Hann…percussive
                c.filterScatter = mv("filter", granFilter[t]) / 100                        // 0…1 lowpass scatter
                let rk = (mv("rate", granRate[t]) - 50) / 50 * 2                           // −2…+2×, centre detent
                c.rate      = abs(rk) < 0.05 ? 0 : rk
                c.attack    = granAttack[t] / 100 * 2.0                                    // 0…2 s fade-in
                c.release   = granRelease[t] / 100 * 4.0                                   // 0…4 s fade-out
                c.mix       = Float(mv("mix", granMix[t]) / 100)                           // 0…1 wet
                c.mode      = granMode[t]
                c.reverse   = granReverse[t]
                c.scrub     = granScrub[t]
                c.level     = 1
                c.pitchRatio = granularPitchRatio[t]
                // Melodic GRAN: the voice bank plays notes; ADSR mirrors the sub engine's
                // knob→seconds mapping exactly so the shared ADSR page feels identical.
                if trackTypes[t] != "texture" {
                    c.synthMode = true
                    let o = tracks[t].osc1
                    c.synA = 0.005 + moddedParam("sound-\(t)-osc1-attack", o.attack) / 100 * 0.5
                    c.synD = 0.05 + moddedParam("sound-\(t)-osc1-decay", o.decay) / 100 * 1.5
                    c.synS = moddedParam("sound-\(t)-osc1-sustain", o.sustain) / 100
                    c.synR = 0.05 + moddedParam("sound-\(t)-osc1-release", o.release) / 100 * 2
                    if granVoice[t] == 1 {
                        // QUANTA: its own control set (knob space → real units; the engine documents each mapping)
                        c.voiceModel = 1
                        c.rootHz = (live || src == nil) ? 261.6255653005986 : 440.0 * pow(2.0, Double(src!.rootMidi - 69) / 12.0)
                        c.qDensity = mv("qDens", qDens[t]) / 100
                        c.qGrain   = mv("qGrain", qGrain[t]) / 100
                        c.qSpray   = mv("qSpray", qSpray[t]) / 100
                        c.qShift   = quantaShiftValue(mv("qShift", qShift[t]))
                        c.qChaos   = mv("qChaos", qChaos[t]) / 100
                        c.qTone    = 1 - mv("qTone", qTone[t]) / 100
                        c.qVelPos  = (mv("qVelPos", qVelPos[t]) - 50) / 50
                        c.qTouch   = mv("qTouch", qTouch[t]) / 100
                        let qr = (mv("qTime", qTime[t]) - 50) / 50 * 2                          // −2…+2×, centre = frozen
                        c.rate = abs(qr) < 0.05 ? 0 : qr
                    }
                }
            }
            cfgs[t] = c
        }
        SynthEngine.shared.setGranular(cfgs)
    }

    /// KEY scatter: semitone transposes a grain may take, drawn from the project scale —
    /// every scale tone within ±1 octave plus the octaves themselves. Built on the main
    /// thread per push; the render thread only ever reads the array.
    private var keyScatterIntervals: [Double] {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        var set = Set<Int>([12, -12])
        for s in iv where s != 0 {
            set.insert(s)
            set.insert(s - 12)
        }
        return set.sorted().map(Double.init)
    }

    func updateGranularPitch(track t: Int, freq: Double) {
        guard let s = sampleFor(trackSampleIds[t][0]) else { return }
        let rootFreq = 440.0 * pow(2.0, Double(s.rootMidi - 69) / 12.0)
        let ratio = freq / rootFreq
        granularPitchRatio[t] = ratio
        pushGranular()
    }

    /// Hand a track's grainer its source buffer (the slot-0 sample). The main thread NEVER touches
    /// the Grainer directly — it only enqueues onto the audio engine's lock-protected pending queue,
    /// which the render thread drains. Buffers shorter than 4 samples are sent as empty so they can
    /// never reach the spawn/mix path.
    func pushGranularBuffer(_ t: Int) {
        guard t >= 0, t < AppState.trackCount, trackEngine[t] == 3 else { return }
        guard let s = sampleFor(trackSampleIds[t][0]), s.buffer.count >= 4 else {
            SynthEngine.shared.setGranularBuffer(track: t, buffer: [], srRatio: 1)   // none / too small → clear
            SynthEngine.shared.setGranularSource(track: t, source: nil)
            granSourceKey[t] = ""
            return
        }
        pushQuantaSource(t, s)
        let engineSR = SynthEngine.shared.currentSampleRate
        let ratio = (s.sampleRate > 0 && engineSR > 0) ? s.sampleRate / engineSR : 1
        // Enqueue before any grainGate on the same gesture so the render thread always drains
        // the buffer handoff before (or in the same block as) spawning is armed.
        SynthEngine.shared.setGranularBuffer(track: t, buffer: s.buffer, srRatio: ratio)
    }
    /// QUANTA's source: the sample's trimmed region with its mip pyramid and loudness gain, built off the main thread and
    /// handed over whole. Skipped (and the engine keeps its source) when nothing it depends on changed.
    private func pushQuantaSource(_ t: Int, _ s: Sample) {
        guard granQuanta(t) else { return }
        let key = "\(s.id)-\(s.trimStart)-\(s.trimEnd)-\(s.gain)-\(s.buffer.count)-\(s.sampleRate)"
        guard granSourceKey[t] != key else { return }
        granSourceKey[t] = key
        granSourceGen[t] += 1
        let gen = granSourceGen[t]
        let buf = s.buffer, a = s.trimStart, b = s.trimEnd, rate = s.sampleRate, gain = s.gain
        let me = self   // AppState lives for the whole run
        DispatchQueue.global(qos: .userInitiated).async {
            let src = GranularSource(buffer: buf, sampleRate: rate, start: a, end: b, trim: gain)
            DispatchQueue.main.async {
                guard me.granSourceGen[t] == gen else { return }
                SynthEngine.shared.setGranularSource(track: t, source: src)
            }
        }
    }
    func pushAllGranularBuffers() { for t in 0..<AppState.trackCount where trackEngine[t] == 3 { pushGranularBuffer(t) } }

    /// Touch-strip playhead scrub (melodic/chord granular). 0 = sample start, 1 = sample end.
    func granularScrub(_ frac: CGFloat) {
        granScrub[track] = Double(min(1, max(0, frac)))
        objectWillChange.send()      // move the waveform playhead live (granScrub isn't @Published)
        pushGranular()
    }

    // v6.1 pad-gated grain playback. A pad press starts grains immediately (sustained while held);
    // a quick release converts to a fixed 2-second burst, a longer hold releases on lift.
    private var grainPressAt: [Date] = Array(repeating: .distantPast, count: AppState.trackCount)
    func grainPadDown(_ t: Int) {
        guard trackEngine[t] == 3, sampleFor(trackSampleIds[t][0]) != nil else { return }
        grainPressAt[t] = Date()
        SynthEngine.shared.grainGate(track: t, action: 1)        // hold: sustain while held
    }
    func grainPadUp(_ t: Int) {
        guard trackEngine[t] == 3 else { return }
        let held = Date().timeIntervalSince(grainPressAt[t])
        SynthEngine.shared.grainGate(track: t, action: held < 0.25 ? 2 : 0)   // tap → 2s burst, hold → release
    }

    /// Set one granular knob param (0…100 knob space) and re-push.
    func setGranularParam(_ t: Int, _ key: String, _ v: Double) {
        let cv = min(100, max(0, v))
        switch key {
        case "grainSize":  granGrainSize[t] = cv
        case "density":    granDensity[t] = cv
        case "jitter":     granJitter[t] = cv
        case "width":      granWidth[t] = cv
        case "rate":       granRate[t] = cv
        case "window":     granWindow[t] = cv
        case "filter":     granFilter[t] = cv
        case "feedback":   granFeedback[t] = cv
        case "pitchRand":  granPitchRand[t] = cv
        case "spray":      granSpray[t] = cv
        case "attack":     granAttack[t] = cv
        case "release":    granRelease[t] = cv
        case "mix":        granMix[t] = cv
        default: break
        }
        objectWillChange.send()
        pushGranular()
    }
    func cycleGranularMode(_ t: Int) { granMode[t] = (granMode[t] + 1) % 3; objectWillChange.send(); pushGranular() }
    func toggleGranularReverse(_ t: Int) { granReverse[t].toggle(); objectWillChange.send(); pushGranular() }

    // ---- M2DX-Core FM push ----
    // MARK: - FM engine

    func pushFM() {
        var cfgs = [FMRuntimeConfig](repeating: FMRuntimeConfig(), count: AppState.trackCount)
        for t in 0..<AppState.trackCount {
            var c = FMRuntimeConfig()
            c.active = trackEngine[t] == 4
            guard c.active else { cfgs[t] = c; continue }
            let fp = fmParams[t]
            func mv(_ key: String, _ base: Double) -> Double { moddedParam("fm-\(t)-\(key)", base) }
            // Bridge: the existing FMTrackParams knob set mapped onto the mk2 engine config
            // (ratio knob drives the A + linked B1/B2 ratios; depth/modLevel drive the two
            // modulator stack levels; the old mod ADSR feeds both atk/dec/end mod envelopes).
            let ratioKnob = mv("ratio", fp.ratio)
            c.ratioC = 1.0
            c.ratioA = FMRatioTable.ratio(knob0to100: ratioKnob)
            let bp = FMRatioBTable.pair(knob0to100: ratioKnob)
            c.ratioB1 = bp.b1; c.ratioB2 = bp.b2
            // TONE macro: one knob, sine → clang. The 1.6 curve keeps early travel gentle
            // (warmth lives in the first quarter); M LVL is a balance trim on the B stack.
            let tone01 = max(0, min(1, mv("fmTone", fp.fmToneEff) / 100))
            let toneCurve = pow(tone01, 1.6)
            c.levA = toneCurve
            c.levB = toneCurve * 0.6 * max(0, min(2, mv("modLevel", fp.modLevel) / 50))
            c.algo = min(7, max(0, Int((mv("algo", fp.algoEff) / 100 * 7).rounded())))
            c.harm = (mv("color", fp.colorEff) - 50) / 50
            c.mix = mv("outMix", fp.outMixEff) / 100
            let prism = fp.prism
            c.voiceModel = prism ? 1 : 0
            // CLASSIC: 0…0.92 of a 0.3-cycle feedback op. PRISM: the knob is the curve's input (β = 2.6·f^1.15 rad)
            c.feedback = mv("feedback", fp.feedback) / 100 * (prism ? 1.0 : 0.92)
            c.carrierLevel = Float(mv("carrierLevel", fp.carrierLevel) / 100)
            c.detune = (mv("detune", fp.detune) - 50) / 50
            c.haunt = mv("haunt", fp.haunt) / 100
            c.attack = 0.002 + mv("attack", fp.attack) / 100 * 0.6
            c.decay = 0.03 + mv("decay", fp.decay) / 100 * 2.0
            c.sustain = mv("sustain", fp.sustain) / 100
            c.release = 0.04 + mv("release", fp.release) / 100 * 3.0
            c.aAtk = 0.001 + mv("modAttack", fp.modAttack) / 100 * 0.5
            c.aDec = 0.02 + mv("modDecay", fp.modDecay) / 100 * 1.8
            c.aEnd = mv("modSustain", fp.modSustain) / 100
            c.bAtk = c.aAtk; c.bDec = c.aDec; c.bEnd = c.aEnd
            if prism {
                // the upper (B) stack lets go sooner — the high partials of a struck tine / bell die before the body —
                // and the modulators now have a release of their own (M REL was not connected on CLASSIC)
                c.bDec = c.aDec * 0.7
                c.modRelease = 0.03 + mv("modRelease", fp.modRelease) / 100 * 2.5
                c.strike = mv("strike", fp.strikeEff) / 100
                c.touch = mv("touch", fp.touchEff) / 100
                c.attack = 0.0005 + mv("attack", fp.attack) / 100 * 0.6
            }
            c.cutoff = mv("cutoff", fp.filterCutoff ?? 100) / 100
            c.resonance = mv("fres", fp.filterRes ?? 0) / 100
            c.filterEnv = mv("fenv", fp.filterEnvAmt ?? 0) / 100
            // mk3 voice extensions — all defaults land on the exact legacy sound
            c.width = mv("width", fp.widthEff) / 100
            c.keyTrack = mv("ktrack", fp.ktrackEff) / 100
            let offsKnob = (mv("offset", fp.offsetEff) - 50) / 50
            c.offsetHz = abs(offsKnob) < 0.02 ? 0 : offsKnob * 8.0     // center detent = truly none
            c.growl = mv("growl", fp.growlEff) / 100
            for si in 0..<4 {
                for di in 0..<4 {
                    let base = fp.matrix[si][di]
                    c.matrix[si * 4 + di] = Float(moddedParam("fm-\(t)-mx-\(si)-\(di)", base) / 100)
                }
            }
            cfgs[t] = c
        }
        SynthEngine.shared.setFM(cfgs)
    }

    /// Migrate legacy FM params (index/tone/level) from older project snapshots.
    private func migrateFMParams(_ params: inout [FMTrackParams]) {
        for t in 0..<params.count {
            if let legacy = params[t].index {
                params[t].depth = legacy
                params[t].index = nil
            }
            if let legacy = params[t].level {
                params[t].carrierLevel = legacy
                params[t].level = nil
            }
            if params[t].tone != nil { params[t].tone = nil }
            params[t].fillMK2Defaults()
        }
    }

    func setFMParam(_ t: Int, _ key: String, _ v: Double, snapRatio: Bool = false) {
        var cv = min(100, max(0, v))
        if key == "ratio" || snapRatio {
            let idx = min(FMRatioTable.values.count - 1,
                          max(0, Int(round(cv / 100 * Double(FMRatioTable.values.count - 1)))))
            cv = Double(idx) / Double(FMRatioTable.values.count - 1) * 100
        }
        switch key {
        case "ratio":        fmParams[t].ratio = cv
        case "fmTone":       fmParams[t].fmTone = cv
        case "algo":         fmParams[t].algo = (cv / 100 * 7).rounded() / 7 * 100   // detent per algorithm
        case "color":        fmParams[t].color = cv
        case "outMix":       fmParams[t].outMix = cv
        case "depth":        fmParams[t].depth = cv
        case "feedback":     fmParams[t].feedback = cv
        case "carrierLevel": fmParams[t].carrierLevel = cv
        case "modLevel":     fmParams[t].modLevel = cv
        case "detune":       fmParams[t].detune = cv
        case "haunt":        fmParams[t].haunt = cv
        case "modAttack":    fmParams[t].modAttack = cv
        case "modDecay":     fmParams[t].modDecay = cv
        case "modSustain":   fmParams[t].modSustain = cv
        case "modRelease":   fmParams[t].modRelease = cv
        case "attack":       fmParams[t].attack = cv
        case "decay":        fmParams[t].decay = cv
        case "sustain":      fmParams[t].sustain = cv
        case "release":      fmParams[t].release = cv
        case "cutoff":       fmParams[t].filterCutoff = cv
        case "fres":         fmParams[t].filterRes = cv
        case "fenv":         fmParams[t].filterEnvAmt = cv
        case "width":        fmParams[t].width = cv
        case "ktrack":       fmParams[t].ktrack = cv
        case "offset":       fmParams[t].offset = cv
        case "growl":        fmParams[t].growl = cv
        case "voice":        fmParams[t].voice = cv
        case "strike":       fmParams[t].strike = cv
        case "touch":        fmParams[t].touch = cv
        default: break
        }
        objectWillChange.send()
        pushFM()
    }

    func setFMMatrix(_ t: Int, row: Int, col: Int, _ v: Double) {
        guard row >= 0, row < 4, col >= 0, col < 4 else { return }
        fmParams[t].matrix[row][col] = min(100, max(0, v))
        objectWillChange.send()
        pushFM()
    }

    // ---- Texture presets (the 8 bottom-row PLAY scenes) — all fields in 0…100 knob space ----
    struct TexturePreset {
        let name: String
        let grainSize, density, jitter, width, rate, window, filter, feedback, pitchRand, spray, attack, release, mix: Double
        let scatter: Int       // 0 FREE · 1 ±OCT · 2 OCT+5 · 3 ±2OCT
        let mode: Int          // 0 fwd · 1 rev · 2 alt (per-grain random direction)
        let reverse: Bool
    }
    // Distinct hue per preset pad — pads carry NO text (color only); the name shows on the display.
    static let texturePresetColors = trackHex
    static let texturePresets: [TexturePreset] = [
        .init(name: "CLOUD",   grainSize: 55, density: 70, jitter: 75,  width: 85,  rate: 50, window: 50, filter: 30, feedback: 12, pitchRand: 6,  spray: 22, attack: 18, release: 45, mix: 100, scatter: 0, mode: 0, reverse: false),
        .init(name: "GLITCH",  grainSize: 8,  density: 60, jitter: 15,  width: 55,  rate: 50, window: 92, filter: 10, feedback: 10, pitchRand: 45, spray: 80, attack: 2,  release: 12, mix: 100, scatter: 3, mode: 2, reverse: false),
        .init(name: "FROZEN",  grainSize: 85, density: 85, jitter: 55,  width: 70,  rate: 50, window: 45, filter: 35, feedback: 55, pitchRand: 2,  spray: 4,  attack: 30, release: 60, mix: 100, scatter: 0, mode: 0, reverse: false),
        .init(name: "REVERSE", grainSize: 60, density: 55, jitter: 45,  width: 60,  rate: 42, window: 15, filter: 25, feedback: 20, pitchRand: 4,  spray: 15, attack: 20, release: 50, mix: 100, scatter: 0, mode: 1, reverse: false),
        .init(name: "RHYTHM",  grainSize: 22, density: 95, jitter: 0,   width: 30,  rate: 50, window: 88, filter: 0,  feedback: 5,  pitchRand: 3,  spray: 25, attack: 1,  release: 8,  mix: 100, scatter: 0, mode: 0, reverse: false),
        .init(name: "SPARSE",  grainSize: 45, density: 15, jitter: 100, width: 95,  rate: 50, window: 30, filter: 55, feedback: 18, pitchRand: 25, spray: 35, attack: 25, release: 55, mix: 90,  scatter: 1, mode: 0, reverse: false),
        .init(name: "SHIMMER", grainSize: 40, density: 80, jitter: 65,  width: 100, rate: 53, window: 50, filter: 15, feedback: 30, pitchRand: 70, spray: 18, attack: 22, release: 50, mix: 100, scatter: 1, mode: 0, reverse: false),
        .init(name: "DEGRADE", grainSize: 15, density: 55, jitter: 40,  width: 50,  rate: 47, window: 70, filter: 70, feedback: 85, pitchRand: 35, spray: 70, attack: 6,  release: 30, mix: 95,  scatter: 3, mode: 2, reverse: false),
    ]
    // Whether a texture track is currently sounding (latched on by a preset pad). UI lit-state.
    @Published var texturePlaying: [Bool] = Array(repeating: false, count: AppState.trackCount)

    // ---- Texture automation lane (top 8×16 grid): a value step-sequencer for one granular param ----
    static let texAutoTargets = ["POSITION", "DENSITY", "GRAIN", "PITCH"]
    @Published var texAutoTarget: [Int] = Array(repeating: 0, count: AppState.trackCount)
    // per track, 64 steps; -1 = no automation at that step, else row 0…7 (top row = max value).
    @Published var texAutoSteps: [[Int]] = Array(repeating: Array(repeating: -1, count: 64), count: AppState.trackCount)

    /// Tap a lane cell: set this column's automation to `row`, or clear it if it was already set there.
    func texAutoSet(_ t: Int, step: Int, row: Int) {
        guard step >= 0, step < 64, row >= 0, row < 8 else { return }
        texAutoSteps[t][step] = (texAutoSteps[t][step] == row) ? -1 : row
        objectWillChange.send()
    }
    func cycleTexAutoTarget(_ t: Int) {
        texAutoTarget[t] = (texAutoTarget[t] + 1) % AppState.texAutoTargets.count
        objectWillChange.send()
        showOverlay("AUTO TGT", AppState.texAutoTargets[texAutoTarget[t]])
    }
    /// Apply the automation value stored at `step` to this track's target param (called from step()).
    func applyTexAuto(_ t: Int, step: Int) {
        let row = texAutoSteps[t][step]; guard row >= 0 else { return }   // no value at this step → hold
        let v = Double(7 - row) / 7.0 * 100                              // top row (0) = max
        switch texAutoTarget[t] {
        case 0:
            guard !texPerformLatched[t] else { return }
            granScrub[t] = v / 100
        case 1:
            guard !texPerformLatched[t] else { return }
            granDensity[t] = v
        case 2: granGrainSize[t] = v
        case 3: granPitchRand[t] = v
        default: break
        }
        pushGranular()
    }

    /// Bottom-row preset pad. Tapping a new preset loads it and latches the texture ON (sustained);
    /// tapping the currently-playing preset again stops it (fades out via the release envelope).
    func texturePresetTap(_ t: Int, _ idx: Int) {
        let live = granSource[t] > 0 && granSource[t] - 1 != t
        guard live || sampleFor(trackSampleIds[t][0]) != nil else { showOverlay("TEXTURE", "LOAD SAMPLE"); return }
        if texturePreset[t] == idx && texturePlaying[t] {
            texturePlaying[t] = false
            SynthEngine.shared.grainGate(track: t, action: 0)   // release → fade out
            showOverlay("TEXTURE", "STOP")
        } else {
            loadTexturePreset(t, idx)                            // pushes buffer + params first
            texturePlaying[t] = true
            SynthEngine.shared.grainGate(track: t, action: 1)   // sustain while latched (after buffer)
        }
    }

    /// The 2D performance surface (upper 3 rows). x = playback position (0…1), y = grain density
    /// (0…1, bottom→top). Values hold after the finger lifts (we never reset them).
    /// Live-only: never reloads a preset scene or re-installs the source buffer.
    func texturePerformXY(_ t: Int, x: Double, y: Double) {
        granScrub[t]   = min(1, max(0, x))
        granDensity[t] = min(100, max(0, y * 100))
        texPerformLatched[t] = true
        objectWillChange.send()
        pushGranular()
    }

    /// Apply preset scene params to AppState. Does not touch live perform scrub/density when latched.
    private func applyTexturePresetParams(_ t: Int, _ p: TexturePreset, resetPerform: Bool) {
        granGrainSize[t] = p.grainSize; granJitter[t] = p.jitter; granWidth[t] = p.width
        granRate[t] = p.rate; granWindow[t] = p.window; granFilter[t] = p.filter
        granFeedback[t] = p.feedback; granPitchRand[t] = p.pitchRand; granScatter[t] = p.scatter
        granSpray[t] = p.spray; granAttack[t] = p.attack; granRelease[t] = p.release; granMix[t] = p.mix
        granMode[t] = p.mode; granReverse[t] = p.reverse
        if resetPerform {
            granDensity[t] = p.density
            texPerformLatched[t] = false
        }
    }

    /// Load one of the 8 Texture scenes onto a track's granular params (also re-pushes the engine).
    func loadTexturePreset(_ t: Int, _ idx: Int) {
        let i = min(AppState.texturePresets.count - 1, max(0, idx))
        let p = AppState.texturePresets[i]
        let switchingScene = texturePreset[t] != i
        texturePreset[t] = i
        if switchingScene || !texPerformLatched[t] {
            applyTexturePresetParams(t, p, resetPerform: switchingScene || !texPerformLatched[t])
        }
        objectWillChange.send()
        pushGranularBuffer(t)   // no-op on audio thread when slot-0 sample unchanged
        pushGranular()
        showOverlay("TEXTURE", p.name)
    }

    // MARK: - FX & LFO config

    func changeFxType(_ slot: Int, _ type: String) {
        let modeId = fxType(type)?.modes.first?.id ?? ""
        var params: [String: Double] = [:]
        for p in fxParams(type, modeId) { params[p] = fxParamDefault(mode: modeId, key: p) }
        if type == "delay" && dlFamilyCode(modeId) < 0 {
            params["TIME"] = knobFromSyncDiv(3)   // seed 1/4 for when sync is enabled (the delay family has its own musical default)
        }
        fxChains[track][slot] = FXSlotConfig(type: type, mode: modeId, params: params, synced: false, syncDiv: 3)
        pushFX()
    }

    /// Cycle to the next mode of the current effect, re-seeding params (MIX carries over).
    func cycleFxMode(_ slot: Int) {
        let t = track
        guard let type = fxType(fxChains[t][slot].type), !type.modes.isEmpty else { return }
        let cur = type.modes.firstIndex { $0.id == fxChains[t][slot].mode } ?? 0
        let next = type.modes[(cur + 1) % type.modes.count]
        let carriedMix = fxChains[t][slot].params["MIX"]
        var params: [String: Double] = [:]
        for p in next.params { params[p] = (p == "MIX" ? carriedMix : nil) ?? fxParamDefault(mode: next.id, key: p) }
        fxChains[t][slot].mode = next.id
        fxChains[t][slot].params = params
        pushFX()
        showOverlay("FX MODE", next.label)
    }
    func setFxParam(_ slot: Int, _ key: String, _ value: Double) {
        fxChains[track][slot].params[key] = value
        pushFX()
    }
    /// Module power dots on the FX / MOD racks.
    func toggleFxBypass(_ slot: Int) {
        fxChains[track][slot].bypass.toggle()
        pushFX()
        showOverlay("FX \(slot + 1)", fxChains[track][slot].bypass ? "OFF" : "ON")
    }
    func toggleLfoEnabled(_ bank: String, _ idx: Int) {
        let t = track
        if bank == "synth" { synthLFOs[t][idx].enabled.toggle() } else { fxLFOs[t][idx].enabled.toggle(); pushFX() }
        let on = (bank == "synth" ? synthLFOs : fxLFOs)[t][idx].enabled
        showOverlay("LFO \(idx + 1)", on ? "ON" : "OFF")
    }
    func updateFxLfo(_ track: Int, _ idx: Int, rate: Double? = nil, depth: Double? = nil) {
        if let r = rate { fxLFOs[track][idx].rate = r }
        if let d = depth { fxLFOs[track][idx].depth = d }
        pushFX()
    }
    func updateSynthLfo(_ track: Int, _ idx: Int, rate: Double? = nil, depth: Double? = nil) {
        if let r = rate { synthLFOs[track][idx].rate = r }
        if let d = depth { synthLFOs[track][idx].depth = d }
    }
    func cycleLfoWave(_ track: Int, _ idx: Int, _ bank: String) {
        if bank == "synth" {
            synthLFOs[track][idx].waveform = (synthLFOs[track][idx].waveform + 1) % lfoWaveNames.count
        } else {
            fxLFOs[track][idx].waveform = (fxLFOs[track][idx].waveform + 1) % lfoWaveNames.count
            pushFX()
        }
    }
    // ---- v5 Phase 4: LFO + delay tempo sync, Phase 5: per-FX tone ----
    func toggleLfoSync(_ track: Int, _ idx: Int, _ bank: String) {
        if bank == "synth" { synthLFOs[track][idx].synced.toggle() }
        else { fxLFOs[track][idx].synced.toggle(); pushFX() }
        let on = (bank == "synth" ? synthLFOs[track][idx].synced : fxLFOs[track][idx].synced)
        showOverlay("LFO \(idx + 1) SYNC", on ? syncDivName((bank == "synth" ? synthLFOs : fxLFOs)[track][idx].syncDiv) : "FREE")
    }
    func cycleLfoDivision(_ track: Int, _ idx: Int, _ bank: String, _ delta: Int) {
        func wrap(_ v: Int) -> Int { ((v % syncDivisions.count) + syncDivisions.count) % syncDivisions.count }
        if bank == "synth" { synthLFOs[track][idx].syncDiv = wrap(synthLFOs[track][idx].syncDiv + delta) }
        else { fxLFOs[track][idx].syncDiv = wrap(fxLFOs[track][idx].syncDiv + delta); pushFX() }
        let d = (bank == "synth" ? synthLFOs : fxLFOs)[track][idx].syncDiv
        showOverlay("LFO \(idx + 1) DIV", syncDivName(d))
    }
    func toggleFxSync(_ slot: Int) {
        let t = track
        var s = fxChains[t][slot]
        guard s.type == "delay" else { return }
        let mode = fxMode(s.type, s.mode)?.id ?? ""
        s.synced.toggle()
        if s.synced {
            let timeKnob = s.params["TIME"] ?? 50
            let div = nearestSyncDiv(seconds: delayFreeTimeSeconds(mode: mode, knob0to100: timeKnob), bpm: bpm)
            s.syncDiv = div
            s.params["TIME"] = knobFromSyncDiv(div)
        }
        fxChains[t][slot] = s
        pushFX()
        if dlFamilyCode(mode) >= 0 {
            showOverlay(s.synced ? "DELAY SYNC" : "DELAY FREE", dlTimeLabel(mode: mode, knob: s.params["TIME"] ?? 50, synced: s.synced, bpm: bpm))
        } else if s.synced {
            showOverlay("DELAY SYNC", delaySyncTimeLabel(divIdx: s.syncDiv, bpm: bpm))
        } else {
            showOverlay("DELAY FREE", delayFreeTimeLabel(mode: mode, knob0to100: s.params["TIME"] ?? 50))
        }
    }
    func cycleFxDivision(_ slot: Int, _ delta: Int) {
        let t = track
        guard fxChains[t][slot].type == "delay", fxChains[t][slot].synced else { return }
        let n = syncDivisions.count
        fxChains[t][slot].syncDiv = ((fxChains[t][slot].syncDiv + delta) % n + n) % n
        fxChains[t][slot].params["TIME"] = knobFromSyncDiv(fxChains[t][slot].syncDiv)
        pushFX()
        showOverlay("DELAY SYNC", delaySyncTimeLabel(divIdx: fxChains[t][slot].syncDiv, bpm: bpm))
    }
    /// Phase 5 tone: bipolar 0…100 with a center detent at 50 (zero-rule bypass).
    func setFxTone(_ slot: Int, _ value: Double) {
        var v = max(0, min(100, value))
        if abs(v - 50) < 5 { v = 50 }                 // center detent
        fxChains[track][slot].tone = v
        pushFX()
    }

    func setMappingLfo(_ track: Int, _ idx: Int, _ bank: String) {
        if let m = mappingLfo, m.track == track, m.idx == idx, m.bank == bank { mappingLfo = nil }
        else { mappingLfo = (track, idx, bank) }
    }
    func assignTarget(_ paramId: String) {
        guard let m = mappingLfo else { return }
        if m.bank == "synth" { synthLFOs[m.track][m.idx].targetId = paramId }
        else { fxLFOs[m.track][m.idx].targetId = paramId; pushFX() }
        mappingLfo = nil
    }
    func setSynthFull(track: Int, osc: Int, key: String, value: Double) {
        var o = osc == 0 ? tracks[track].osc1 : tracks[track].osc2
        switch key {
        case "waveform": o.waveform = value
        case "octave": o.octave = value
        case "filter": o.filter = value
        case "resonance": o.resonance = value
        case "attack": o.attack = value
        case "decay": o.decay = value
        case "sustain": o.sustain = value
        case "release": o.release = value
        default: break
        }
        if osc == 0 { tracks[track].osc1 = o } else { tracks[track].osc2 = o }
        if key == "filter" || key == "resonance" { pushTrackFilter(track) }
    }
    /// Live filter: push the current (LFO- and strip-resolved) cutoff+resonance to any voices already
    /// sounding on this track, so a filter/resonance sweep is heard on a held note — not only on the
    /// next trigger. No-op for engines that don't use the subtractive/wavetable ladder voices.
    func pushTrackFilter(_ t: Int) {
        guard trackEngine[t] == 0 || trackEngine[t] == 1 else { return }
        let (p1, p2) = resolveSynth(t)
        SynthEngine.shared.setTrackFilter(track: t, c1: p1.cutoff, r1: p1.resonance,
                                          c2: p2.cutoff, r2: p2.resonance)
    }
    func setDrumParam(track: Int, pad: Int, key: String, value: Double) {
        switch key {
        case "pitch": drumParams[track][pad].pitch = value
        case "decay": drumParams[track][pad].decay = value
        case "punch": drumParams[track][pad].punch = value
        case "noise": drumParams[track][pad].noise = value
        default: break
        }
    }

    // ---- follow / harmonize ----
    /// A chord became audible (`source` 0…7 = a sequenced chord track, 8 = a live pad). A sequenced chord replaces a live
    /// one; several chord tracks add up (SNAP/LINE hear the union of what is sounding; TRANSPOSE follows the newest).
    func registerChord(source: Int, ref: ChordRef?, freqs: [Double]) {
        var m: UInt16 = 0
        for f in freqs where f > 0 { m |= 1 << UInt16(mod12(midiOfFreq(f))) }
        chordStamp += 1
        if source < AppState.livePadSource { chordSources[AppState.livePadSource] = nil }
        chordSources[source] = ChordSource(ref: ref, mask: m, stamp: chordStamp, freqs: freqs.filter { $0 > 0 })
        refreshActiveChord()
    }
    func dropChordSource(_ source: Int) {
        guard chordSources[source] != nil else { return }
        chordSources[source] = nil
        refreshActiveChord()
    }
    /// Stopping the transport ends the sequenced harmony; a chord played live stays until something replaces it.
    func dropSequencedChordSources() {
        for t in 0..<AppState.trackCount { chordSources[t] = nil }
        refreshActiveChord()
    }
    /// Forget chord sources that are no longer audible harmony: a chord track that is muted, empty or no longer a chord track.
    func pruneChordSources() {
        for t in 0..<AppState.trackCount where chordSources[t] != nil {
            if trackTypes[t] != "chord" || muted[t] || !(chordTrackProgression[t]?.contains { $0 != nil } ?? false) { chordSources[t] = nil }
        }
        refreshActiveChord()
    }
    func refreshActiveChord() {
        var union: UInt16 = 0
        var newest: ChordSource? = nil
        for (_, c) in chordSources { union |= c.mask; if newest == nil || c.stamp > newest!.stamp { newest = c } }
        currentChordPCs = (0..<12).filter { union & (1 << UInt16($0)) != 0 }
        activeChordRef = newest?.ref
        droneNewest = newest
        pushDroneChords()
    }
    private func mod12(_ x: Int) -> Int { ((x % 12) + 12) % 12 }
    private func midiOfFreq(_ f: Double) -> Int { Int((69 + 12 * log2(f / 440)).rounded()) }
    private var chordMaskNow: UInt16 { currentChordPCs.reduce(0) { $0 | (1 << UInt16($1)) } }

    /// SNAP kept for callers that hold a frequency: nearest chord tone, deterministic (no memory).
    func snapToChord(_ f: Double) -> Double {
        guard !currentChordPCs.isEmpty, f > 0 else { return f }
        let m = midiOfFreq(f)
        let out = FollowLine.snap(m, mask: chordMaskNow, prevSrc: nil, prevOut: nil)
        return out == m ? f : 440 * pow(2.0, Double(out - 69) / 12)
    }

    /// The note FOLLOW plays for a grid note, stateless (used wherever a pitch is only being looked up: the arp,
    /// strum recording, readouts). Modes: 0 SNAP · 1 TRANSPOSE (register-folded) · 2 LINE (stateless = SNAP).
    func noteFreqFollow(_ track: Int, _ degree: Int, _ oct: Int) -> Double {
        followResolve(track, degree, oct, strong: true, stateful: false)
    }

    /// The plain grid note in the global key (FOLLOW off).
    func plainFreq(_ degree: Int, _ oct: Int) -> Double { Theory.freq(root: root, scale: scale, degree: degree, octaveShift: oct) }

    /// The stepped note a sequencer step plays. LINE / SNAP remember the previous note per track so ties and passing
    /// tones are decided musically; `strong` = on a beat or a held note.
    func followNote(_ track: Int, _ degree: Int, _ oct: Int, strong: Bool) -> Double {
        followResolve(track, degree, oct, strong: strong, stateful: true)
    }

    private func followResolve(_ track: Int, _ degree: Int, _ oct: Int, strong: Bool, stateful: Bool) -> Double {
        let plain = plainFreq(degree, oct)
        guard follow[track], trackTypes[track] == "melodic" else { return plain }
        let mode = followMode[track]
        if mode == 1 {                                             // TRANSPOSE: parallel, in the chord's own scale
            guard let ref = activeChordRef else { return plain }
            let shifted = Theory.freq(root: ref.root, scale: ref.scale, degree: degree + ref.degree, octaveShift: oct)
            let rootShift = midiOfFreq(Theory.freq(root: ref.root, scale: ref.scale, degree: ref.degree, octaveShift: 0))
                          - midiOfFreq(Theory.freq(root: root, scale: scale, degree: 0, octaveShift: 0))
            let k = FollowLine.foldOctaves(rootShift: rootShift)
            return shifted * pow(2.0, Double(k))
        }
        let mask = chordMaskNow
        guard mask != 0 else { return plain }
        let m = midiOfFreq(plain)
        let ps = stateful ? followPrevSrc[track] : nil, po = stateful ? followPrevOut[track] : nil
        let out = mode == 2 ? FollowLine.line(m, mask: mask, strong: strong, prevSrc: ps, prevOut: po)
                            : FollowLine.snap(m, mask: mask, prevSrc: ps, prevOut: po)
        if stateful { followPrevSrc[track] = m; followPrevOut[track] = out }
        return out == m ? plain : 440 * pow(2.0, Double(out - 69) / 12)
    }

    func resetFollowMemory() {
        followPrevSrc = Array(repeating: nil, count: AppState.trackCount); followPrevOut = Array(repeating: nil, count: AppState.trackCount)
    }

    // ---- mixer ----
    func effGain(_ t: Int) -> Double {
        if muted[t] { return 0 }
        if soloed.contains(true) && !soloed[t] { return 0 }
        let linearVal = vol[t] / 100
        return linearVal * linearVal * linearVal
    }
    // MARK: - Mixer (vol / pan / mute / solo / follow)

    func pushGains() { SynthEngine.shared.setTrackGains((0..<AppState.trackCount).map { Float(effGain($0)) }) }
    func pushPan() { SynthEngine.shared.setTrackPans(pan.map { Float($0 / 100) }) }
    func setVol(_ t: Int, _ v: Double) { vol[t] = max(0, min(100, v)); pushGains() }
    func setPan(_ t: Int, _ v: Double) { pan[t] = max(0, min(100, v)); pushPan() }
    func toggleMuteMix(_ t: Int) { muted[t].toggle(); pushGains(); pruneChordSources() }
    func toggleSolo(_ t: Int) { soloed[t].toggle(); pushGains() }
    /// FOLLOW modes: 0 SNAP = chord tones only · 2 LINE = your melody, chord tones where it matters ·
    /// 1 TRANSPOSE = the line moves with the chord (parallel, nearest register). Cycle: OFF → SNAP → LINE → TRANSPOSE.
    static func followModeName(_ m: Int, long: Bool = false) -> String {
        m == 2 ? "LINE" : m == 1 ? (long ? "TRANSPOSE" : "TRANS") : "SNAP"
    }
    func toggleFollow(_ t: Int) {
        if !follow[t] {
            follow[t] = true; followMode[t] = 0
        } else if followMode[t] == 0 {
            followMode[t] = 2
        } else if followMode[t] == 2 {
            followMode[t] = 1
        } else {
            follow[t] = false
        }
        resetFollowMemory()
        showOverlay("FOLLOW", follow[t] ? AppState.followModeName(followMode[t], long: true) : "OFF")
    }

    // A4: flip the melodic grid between scale-locked and chromatic.
    func toggleChromatic(_ t: Int) {
        chromatic[t].toggle()
        showOverlay("MEL GRID", chromatic[t] ? "CHROMATIC" : "IN-SCALE")
    }

    func toggleDrumShowSamples() {
        drumShowSamples[track].toggle()
        showOverlay("DRUM GRID", drumShowSamples[track] ? "SAMPLES" : "SYNTH KIT")
    }

    func toggleDrumFxTarget(track: Int, slot: Int) {
        guard track >= 0 && track < AppState.trackCount && slot >= 0 && slot < 8 else { return }
        drumFxTarget[track][slot].toggle()
    }

enum SampleBrowserItem: Identifiable, Equatable {
    case diskImport
    case importFile
    case recordMic
    case unassign
    case sample(Sample)

    var id: String {
        switch self {
        case .diskImport: return "diskImport"
        case .importFile: return "importFile"
        case .recordMic: return "recordMic"
        case .unassign: return "unassign"
        case .sample(let s): return s.id.uuidString
        }
    }

    static func == (lhs: SampleBrowserItem, rhs: SampleBrowserItem) -> Bool {
        return lhs.id == rhs.id
    }
}

    // ---- sampler library + assignment ----
    // MARK: - Samples (library, browser, assign)

    func sampleFor(_ id: UUID?) -> Sample? { guard let id else { return nil }; return sampleLibrary.first { $0.id == id } }

    func sampleBrowserItems() -> [SampleBrowserItem] {
        var items: [SampleBrowserItem] = [.diskImport, .importFile, .recordMic]
        if let tgt = sampleAssignTarget, tgt.slot < 16, trackSampleIds[tgt.track][tgt.slot] != nil {
            items.append(.unassign)
        }
        for s in sampleLibrary {
            items.append(.sample(s))
        }
        return items
    }

    func refreshDocumentFiles() {
        let fileManager = FileManager.default
        let documentsURL = appDocumentsDirectory()
        do {
            let fileURLs = try fileManager.contentsOfDirectory(at: documentsURL, includingPropertiesForKeys: nil)
            let audioExtensions = ["wav", "mp3", "m4a", "aif", "aiff"]
            self.documentFiles = fileURLs.filter { url in
                let ext = url.pathExtension.lowercased()
                return audioExtensions.contains(ext)
            }.sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
        } catch {
            print("Error scanning documents: \(error)")
            self.documentFiles = []
        }
    }

    var sampleBrowserItemsCount: Int {
        if sampleBrowserSubmenu == "documents" {
            return max(1, documentFiles.count)
        }
        return sampleBrowserItems().count
    }

    func sampleBrowserMove(_ d: Int) {
        let count = sampleBrowserItemsCount
        guard count > 0 else { return }
        sampleBrowserCursor = max(0, min(count - 1, sampleBrowserCursor + d))
    }

    func sampleBrowserEnter(shift: Bool = false) {
        if sampleBrowserSubmenu == "documents" {
            guard !documentFiles.isEmpty else { return }
            guard sampleBrowserCursor >= 0 && sampleBrowserCursor < documentFiles.count else { return }
            let fileURL = documentFiles[sampleBrowserCursor]
            if let tgt = sampleAssignTarget {
                importSample(url: fileURL, track: tgt.track, slot: tgt.slot)
            }
            sampleBrowserOpen = false
            sampleAssignTarget = nil
            sampleBrowserSubmenu = nil
            if trackTypes[track] != "drum" { sampleAssignMode = false }
            return
        }

        let items = sampleBrowserItems()
        guard sampleBrowserCursor >= 0 && sampleBrowserCursor < items.count else { return }
        switch items[sampleBrowserCursor] {
        case .diskImport:
            refreshDocumentFiles()
            sampleBrowserSubmenu = "documents"
            sampleBrowserCursor = 0
        case .importFile:
            if !shift { browserLoadFromFiles() }
        case .recordMic:
            if !shift { browserRecord() }
        case .unassign:
            if !shift {
                if let tgt = sampleAssignTarget {
                    unassignSample(track: tgt.track, slot: tgt.slot)
                }
                sampleBrowserOpen = false
                sampleAssignTarget = nil
                if trackTypes[track] != "drum" { sampleAssignMode = false }
            }
        case .sample(let s):
            if shift {
                // Delete sample from library
                deleteSample(s.id)
                showOverlay("DELETED", String(s.name.prefix(12)).uppercased())
                // Adjust cursor if out of bounds now
                let count = sampleBrowserItemsCount
                if sampleBrowserCursor >= count {
                    sampleBrowserCursor = max(0, count - 1)
                }
            } else {
                chooseSampleFromBrowser(s.id)
            }
        }
    }

    // ---- v9 Part 3: sample assignment flow ----
    /// Entry from the SOUND "SAMPLE · PRESS ENTER" prompt (ENTER on a sampler-engine track).
    /// Drum → arm the glowing pad-select mode; melodic/chord → open the browser straight onto slot 0.
    func beginSampleAssign() {
        let t = track
        if trackTypes[t] == "drum" {
            let slot = selectedSamplePad[t]
            openSampleBrowser(track: t, slot: slot)
        } else {
            guard trackEngine[t] == 2 || trackEngine[t] == 3 else { return }
            openSampleBrowser(track: t, slot: 0)
        }
    }
    /// A glowing drum pad was tapped while in assignment mode → browse for that one pad.
    func padTappedForAssign(slot: Int) { openSampleBrowser(track: track, slot: slot) }

    func openSampleBrowser(track t: Int, slot: Int) {
        sampleAssignTarget = (t, slot)
        sampleBrowserCursor = 0
        sampleBrowserOpen = true
        sampleBrowserSubmenu = nil // reset submenu when browser is opened
    }
    /// Assign an already-loaded library sample to the pending target.
    func chooseSampleFromBrowser(_ id: UUID) {
        guard let tgt = sampleAssignTarget else { return }
        assignSample(id, track: tgt.track, slot: tgt.slot)
        if tgt.slot == 0 && trackEngine[tgt.track] == 3 { pushGranularBuffer(tgt.track); pushGranular() }
        showOverlay("ASSIGNED", String(sampleFor(id)?.name.prefix(12).uppercased() ?? "SAMPLE"))
        sampleBrowserOpen = false
        sampleAssignTarget = nil
        sampleBrowserSubmenu = nil
        // Drum stays armed so more pads can be assigned; melodic/chord is one-and-done.
        if trackTypes[track] != "drum" { sampleAssignMode = false }
        else {
            // Auto-switch to sample view when sample is assigned on a drum track
            drumShowSamples[track] = true
        }
    }
    /// Browser → import a brand-new file into the pending slot (fileImporter assigns + appends to library).
    func browserLoadFromFiles() {
        guard let tgt = sampleAssignTarget else { return }
        beginImport(track: tgt.track, slot: tgt.slot)
        sampleBrowserOpen = false; sampleAssignTarget = nil
    }
    /// Browser → record a new sample straight into the pending slot.
    func browserRecord() {
        guard let tgt = sampleAssignTarget else { return }
        toggleSampleRecord(track: tgt.track, slot: tgt.slot)
        sampleBrowserOpen = false; sampleAssignTarget = nil
    }
    /// Back out one level: close the browser, or exit the whole assignment mode (MENU).
    func sampleAssignBack() {
        if sampleBrowserSubmenu != nil {
            sampleBrowserSubmenu = nil
            sampleBrowserCursor = 0
        } else if sampleBrowserOpen {
            sampleBrowserOpen = false
            sampleAssignTarget = nil
        } else {
            exitSampleAssign()
        }
    }
    func exitSampleAssign() {
        sampleAssignMode = false; sampleBrowserOpen = false; sampleAssignTarget = nil; sampleBrowserSubmenu = nil
    }

    /// The sample currently in focus for SOUND editing on track t (drum: selected slot; else slot 0).
    func editingSlot(_ t: Int) -> Int { trackTypes[t] == "drum" ? selectedSamplePad[t] : 0 }
    func editingSampleId(_ t: Int) -> UUID? {
        if trackTypes[t] != "drum", !trackZones[t].isEmpty { return trackZones[t][min(selectedZone[t], trackZones[t].count - 1)].sampleId }
        return trackSampleIds[t][editingSlot(t)]
    }
    func editingSample(_ t: Int) -> Sample? { sampleFor(editingSampleId(t)) }
    func trackHasSample(_ t: Int) -> Bool {
        trackTypes[t] == "drum" ? trackSampleIds[t].contains { $0 != nil } : (trackSampleIds[t][0] != nil || !trackZones[t].isEmpty)
    }

    func reloadSampleForTrack(track t: Int) {
        guard t >= 0, t < AppState.trackCount else { return }
        
        let isDrum = trackTypes[t] == "drum"
        var slots: [Int] = []
        var samples: [Sample] = []
        
        if isDrum {
            // Drum pads play through the engine's one-shot player (triggerSampleDrum), so the
            // AudioKit sampler for a drum track stays empty — no duplicate copy of the kit.
        } else {
            if !trackZones[t].isEmpty {
                // MULTI-SAMPLE: one engine zone per mapped slot (explicit key / velocity ranges, optional root + tune override)
                for (i, z) in trackZones[t].enumerated() {
                    guard var s = sampleFor(z.sampleId) else { continue }
                    s.zoneLowKey = z.lowKey; s.zoneHighKey = z.highKey; s.zoneLowVel = z.lowVel; s.zoneHighVel = z.highVel
                    if let r = z.rootMidi { s.rootMidi = r }
                    s.tuneCents += z.tuneCents
                    slots.append(i); samples.append(s)
                }
            } else if let sampleId = trackSampleIds[t][0],
               let sample = sampleFor(sampleId) {
                slots.append(0)
                samples.append(sample)
            }
        }
        syncSamplerRouting(t)
        SynthEngine.shared.setSamplerOptions(track: t, velocityFade: samplerVelFade[t], legacyInterpolation: samplerLegacy[t])
        
        SynthEngine.shared.reloadSamplesForTrack(track: t, slots: slots, samples: samples, isDrum: isDrum)
    }

    /// Import an audio file (B2) into the library and assign it to (track, slot). Embedded in project (B3).
    func importSample(url: URL, track t: Int, slot: Int) {
        showOverlay("IMPORTING...", "PLEASE WAIT")
        SampleLoader.loadAsync(url: url) { [weak self] sample in
            guard let self else { return }
            if let s = sample {
                self.sampleLibrary.append(s)
                self.assignSample(s.id, track: t, slot: slot, reload: false)
                self.reloadSampleForTrack(track: t)
                self.showOverlay("IMPORT", String(s.name.prefix(12)).uppercased())
                if slot == 0 && self.trackEngine[t] == 3 { self.pushGranularBuffer(t); self.pushGranular() }
                self.autosaveProject()
            } else {
                self.showOverlay("IMPORT", "FAILED")
            }
        }
    }

    /// Non-destructive edit of the focused sample (trim/gain/root markers into the full buffer).
    func updateEditingSample(_ t: Int, _ mutate: (inout Sample) -> Void) {
        guard let id = editingSampleId(t),
              let i = sampleLibrary.firstIndex(where: { $0.id == id }) else { return }
        mutate(&sampleLibrary[i])
        reloadSampleForTrack(track: t)
        // QUANTA plays the trimmed region (and the sample's gain trim); CLASSIC GRAN always read the whole buffer
        if granQuanta(t) { pushQuantaSource(t, sampleLibrary[i]) }
    }

    /// Remove a sample from a slot without deleting it from the library (library mgmt lives in the menu).
    func unassignSample(track t: Int, slot: Int) {
        trackSampleIds[t][slot] = nil
        reloadSampleForTrack(track: t)
        if slot == 0 && trackEngine[t] == 3 { pushGranularBuffer(t); pushGranular() }
    }

    /// CLEAR: stop the focused sample being used by this track. Never touches the library or the WAV on disk (other tracks, zones
    /// and project slots may point at it; `deleteSample` + the Samples/Unreferenced parking is the only path that removes files).
    /// Drum: the selected pad's sample. Melodic MULTI: only the SELECTED zone leaves the mapping (the rest keeps playing).
    /// Melodic single sample: the track has no sample afterwards. Returns false when there was nothing to clear.
    @discardableResult
    func clearSample(track t: Int) -> Bool {
        guard t >= 0, t < AppState.trackCount else { return false }
        if trackTypes[t] == "drum" {
            let slot = editingSlot(t)
            guard trackSampleIds[t][slot] != nil else { return false }
            unassignSample(track: t, slot: slot)
        } else if !trackZones[t].isEmpty {
            removeZone(track: t, index: min(selectedZone[t], trackZones[t].count - 1))
        } else if trackSampleIds[t][0] != nil {
            unassignSample(track: t, slot: 0)
        } else { return false }
        showOverlay("SAMPLE", trackHasSample(t) ? "ZONE CLEARED" : "CLEARED")
        autosaveProject()
        objectWillChange.send()
        return true
    }

    // ---- on-device recording (B2 hot spot) ----
    @Published var recordingSample = false
    func toggleSampleRecord(track t: Int, slot: Int) {
        if recordingSample {
            let s = SampleRecorder.shared.stop(name: "REC \(sampleLibrary.count + 1)")
            recordingSample = false
            SynthEngine.shared.ensureRunning()          // resume the render engine after session juggling
            if let s { sampleLibrary.append(s); assignSample(s.id, track: t, slot: slot, reload: false)
                reloadSampleForTrack(track: t)
                if slot == 0 && trackEngine[t] == 3 { pushGranularBuffer(t); pushGranular() }   // refresh grain source
                showOverlay("RECORDED", "\(s.buffer.count) SMP") }
            else { showOverlay("RECORD", "EMPTY") }
        } else {
            showOverlay("RECORD", "ARMING…")
            SampleRecorder.shared.start { [weak self] ok in
                self?.recordingSample = ok
                self?.showOverlay("RECORD", ok ? "● TAP TO STOP" : "MIC DENIED")
            }
        }
    }

    func renameSample(_ id: UUID, _ name: String) {
        if let i = sampleLibrary.firstIndex(where: { $0.id == id }) { sampleLibrary[i].name = name }
    }
    func deleteSample(_ id: UUID) {
        sampleLibrary.removeAll { $0.id == id }
        for t in 0..<AppState.trackCount {
            var changed = false
            for s in 0..<trackSampleIds[t].count where trackSampleIds[t][s] == id {
                trackSampleIds[t][s] = nil
                changed = true
            }
            if changed {
                reloadSampleForTrack(track: t)
            }
        }
        pushAllGranularBuffers(); pushGranular()   // a granular track must stop grinding it too
        purgeUnreferencedSampleFiles()
    }

    /// Park (never delete) sample WAVs nothing points to any more. A file survives if the live library, ANY
    /// project slot (incl. its recovery copies) or ANY sound preset references it — or if it is
    /// younger than 10 minutes (a recording/import may not have reached a save yet). Background.
    func purgeUnreferencedSampleFiles() {
        let live = Set(sampleLibrary.flatMap { [$0.fileRelativePath, $0.fileRelativePathR].compactMap { $0 } })
        let docs = documentsURL
        saveQueue.async {
            let fm = FileManager.default
            var referenced = live
            let pattern = try? NSRegularExpression(pattern: "Samples\\\\?/[0-9A-Fa-f-]+\\.wav")
            for sub in ["Projects", "SoundPresets"] {
                let dir = docs.appendingPathComponent(sub)
                for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
                where u.pathExtension == "json" {
                    guard let text = try? String(contentsOf: u, encoding: .utf8), let re = pattern else { continue }
                    for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                        if let r = Range(m.range, in: text) {
                            referenced.insert(text[r].replacingOccurrences(of: "\\/", with: "/"))
                        }
                    }
                }
            }
            let samplesDir = docs.appendingPathComponent("Samples")
            let cutoff = Date().addingTimeInterval(-600)
            for u in (try? fm.contentsOfDirectory(at: samplesDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            where u.pathExtension == "wav" && !referenced.contains("Samples/\(u.lastPathComponent)") {
                let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                // Never destroy a user recording: an unreferenced file is parked in Samples/Unreferenced, not deleted.
                if let m, m < cutoff {
                    let park = samplesDir.appendingPathComponent("Unreferenced")
                    try? fm.createDirectory(at: park, withIntermediateDirectories: true)
                    let dst = park.appendingPathComponent(u.lastPathComponent)
                    if !fm.fileExists(atPath: dst.path) { try? fm.moveItem(at: u, to: dst) }
                }
            }
        }
    }

    // ---- sampler triggering ----
    /// Drum one-shot: the pad's sample, trimmed, at native pitch, sample-accurate at `schedSample`.
    /// Performance FX act on it exactly as on the synth kit (they used to be MUTE/GATE/SPIRAL only,
    /// and SPIRAL shifted the sampler's MIDI note onto *other* pads' samples or silence).
    func triggerSampleDrum(track t: Int, slot: Int, level: Double = 1.0, isTargeted: Bool? = nil) {
        guard let s = sampleFor(trackSampleIds[t][slot]), s.trimmedLength > 1 else { return }
        let targeted = isTargeted ?? (drumFxTarget[t].contains(true) ? drumFxTarget[t][slot % 8] : true)
        let sampleSR = s.sampleRate > 0 ? s.sampleRate : SynthEngine.shared.currentSampleRate
        var rate = sampleSR / SynthEngine.shared.currentSampleRate
        var buf = preparedDrumSample(s)
        if let fx = activePerfFx, activePerfFxTrack == t, targeted {
            switch fx {
            case 6, 7:   // SPIRAL DN / UP — each successive hit pitches further (±2 st per hit, ≤ 2 oct)
                perfFxHitCount += 1
                let semis = Double(min(24, perfFxHitCount * 2)) * (fx == 6 ? -1 : 1)
                rate *= pow(2.0, semis / 12.0)
            default:
                buf = applyBufferPerformanceFx(buf: buf, fx: fx, sampleRate: sampleSR)
            }
        }
        guard !buf.isEmpty else { return }
        SynthEngine.shared.playSample(buffer: buf, startFrame: 0, endFrame: buf.count, rate: rate,
                                      level: s.gain * level, track: t, atSample: schedSample, pan: notePan(t))
    }

    /// Trimmed + declicked copy of a drum sample, cached per (sample, trim) so repeated hits share
    /// one buffer (no per-hit copy). 1 ms fade-in (the old sampler's attack) and, when the end is
    /// trimmed mid-waveform, a 2 ms fade-out.
    private var drumSampleCache: [String: [Float]] = [:]
    private func preparedDrumSample(_ s: Sample) -> [Float] {
        let key = "\(s.id)-\(s.trimStart)-\(s.trimEnd)-\(s.buffer.count)"
        if let hit = drumSampleCache[key] { return hit }
        var b = Array(s.buffer[s.trimStart..<s.trimEnd])
        let sr = s.sampleRate > 0 ? s.sampleRate : 48_000
        let fadeIn = min(b.count / 4, Int(sr * 0.001))
        for i in 0..<fadeIn { b[i] *= Float(i) / Float(fadeIn) }
        if s.trimEnd < s.buffer.count {
            let fadeOut = min(b.count / 4, Int(sr * 0.002))
            for i in 0..<fadeOut { b[b.count - 1 - i] *= Float(i) / Float(fadeOut) }
        }
        if drumSampleCache.count > 48 { drumSampleCache.removeAll() }
        drumSampleCache[key] = b
        return b
    }
    /// A pitched voice for melodic/chord tracks: plays the loaded sample (varispeed) if the track has
    /// one, otherwise the synth. Single funnel so every note path (pads, strum, sequencer) is sample-aware.
    func playPitched(track t: Int, freq: Double, level rawLevel: Double, p1: SubOscParams, p2: SubOscParams) {
        // Live pad strike velocity (1 outside a pad press; sequenced notes carry their own).
        let level = schedSample == 0 ? min(1, rawLevel * StrikeContext.scale) : rawLevel
        // Arp capture: while the transport runs, live-held notes (pads, chord pads, MIDI in —
        // anything gated) enter the pool instead of sounding; the arp clock deals them out.
        // The arp's own fires (arpFiring) and one-shots (strum/harp, gate 0) pass through.
        if pendingGateId != 0, !arpFiring, arpCaptures(t) {
            arpAddLive(t: t, freq: freq, vel: level, gateId: pendingGateId)
            return
        }
        if trackEngine[t] == 5 {
            midiOutNoteOn(track: t, freq: freq, level: level)
            return
        }
        if trackEngine[t] == 3 {
            // Granular synth: every note is a voice in the grainer's bank, scheduled on the
            // sample grid like sub/FM notes. Ratio is computed here (rootMidi is main-thread).
            // LIVE source plays the ring "as recorded" at C4 — play C4 to hear it unshifted.
            let live = granSource[t] > 0 && granSource[t] - 1 != t
            let rootFreq: Double
            if live {
                rootFreq = 261.6255653005986
            } else {
                guard let s = sampleFor(trackSampleIds[t][0]), s.buffer.count >= 4 else { return }
                rootFreq = 440.0 * pow(2.0, Double(s.rootMidi - 69) / 12.0)
            }
            pushGranular()   // fresh ADSR/params ride with the note (same contract as pushFM)
            SynthEngine.shared.granNoteOn(track: t, ratio: freq / rootFreq, level: level,
                                          gateId: pendingGateId, atSample: schedSample)
            return
        }
        if trackEngine[t] == 6 {
            // DRONE: in KEYS the track's own notes are the chord (released by their gate like every engine);
            // in FOLLOW the drone holds the instrument's chord and the track's own notes play the LEAD on top,
            // kept in that chord's scale (so a climb carries the tune with it). OCTAVE moves the drone, not the lead.
            if droneParams[t].keys {
                let m = 69 + 12 * log2(freq / 440) + 12 * Double(droneParams[t].octave)
                SynthEngine.shared.droneNoteOn(track: t, midi: m, gateId: pendingGateId, atSample: schedSample)
            } else {
                let m = droneLeadMidi(t, 69 + 12 * log2(freq / 440))
                SynthEngine.shared.droneLeadOn(track: t, midi: m, level: level, gateId: pendingGateId, atSample: schedSample)
            }
            return
        }
        if trackEngine[t] == 4 {
            pushFM()
            SynthEngine.shared.fmNoteOn(freq: freq, level: level, track: t,
                                        gateId: pendingGateId, atSample: schedSample, pan: notePan(t))
            return
        }
        // Engine selection is authoritative: a sample that is merely assigned (or cached) never plays under another engine.
        if trackEngine[t] == 2 && SynthEngine.shared.samplerIsNative {
            // SMPL (portable engine): sample-accurate on the render clock, like every other voice.
            triggerSamplePitched(track: t, freq: freq, level: level)
        } else if trackEngine[t] == 2 {
            // AudioKit sampler node: can't take a sample time — wall-clock shim to the boundary.
            let note = Int(round(12.0 * log2(freq / 440.0) + 69.0))
            let gid = pendingGateId
            atScheduledWallTime {
                SynthEngine.shared.triggerSamplerMelodicOn(track: t, note: note, level: level, gateId: gid)
            }
        } else {
            SynthEngine.shared.noteOn(freq: freq, track: t, level: level, p1: p1, p2: p2,
                                      gateId: pendingGateId, atSample: schedSample, pan: notePan(t))
        }
    }

    /// Accidental of the step being fired (set around a sequenced step's triggers).
    var stepSemi = 0

    // ---- SPREAD (per-note stereo scatter) ----
    /// Set around a sequenced step's triggers (seeded pan); nil = live notes, which roll fresh.
    var stepNotePan: Float? = nil
    /// Stereo offset for the next note on track `t` (−0.8…0.8 at SPREAD 100; 0 = centred).
    func notePan(_ t: Int) -> Float {
        guard t >= 0, t < AppState.trackCount, seqSpread[t] > 0 else { return 0 }
        if let p = stepNotePan { return p }
        return Float(Double.random(in: -1...1) * Double(seqSpread[t]) / 100 * 0.8)
    }

    // ---- Held-pad sustain (gating) ----
    // A pad/chord press opens a gate; everything it triggers synchronously is tagged with the same
    // gateId (so a whole chord releases together). `pendingGateId` is non-zero only for the duration
    // of that synchronous press handler — every other trigger path (sequencer, strum, harp) sees 0
    // and stays one-shot. Main-thread only, so a plain counter is safe.
    private var gateSeq = 0
    var pendingGateId = 0
    // MARK: - Gates & sample playback

    func nextGateId() -> Int { gateSeq &+= 1; if gateSeq == 0 { gateSeq = 1 }; return gateSeq }
    /// Run `body` (the press's note triggers) with the gate open, then restore the previous gate
    /// (gates nest now that scheduled/shimmed triggers can re-enter inside a press handler).
    func withGate(_ gid: Int, _ body: () -> Void) {
        let prev = pendingGateId; pendingGateId = gid; body(); pendingGateId = prev
    }
    func releaseGate(_ gid: Int) {
        finalizeRecordHold(gid)                     // if this gate was being recorded, stamp its length
        arpReleaseGate(gid)                         // live arp-pool notes leave with their gate
        SynthEngine.shared.noteOff(gateId: gid)
        midiReleaseGate(gid)
    }

    // ---- MIDI OUT triggering (trackEngine == 5) ----
    // Every note-on is paired with an explicit note-off: gate-held notes (pads/chords/gated
    // sequencer steps) ride the same gateId as the synth voices; ungated one-shots get a
    // step-length note so external instruments never hang.
    private var midiGateNotes: [Int: [(note: Int, ch: Int, dest: Int)]] = [:]

    private func midiOutNoteOn(track t: Int, freq: Double, level: Double) {
        let raw = Int((12.0 * log2(freq / 440.0) + 69.0).rounded()) + midiOutTranspose[t]
        let note = max(0, min(127, raw))
        let vel = midiOutVel[t] > 0 ? midiOutVel[t] : max(1, min(127, Int(level * 127)))
        let ch = midiOutChannel[t], dest = midiOutDest[t]
        // Sequenced notes carry the step boundary as a CoreMIDI host-time stamp, so external
        // gear plays the same sample grid the internal voices do.
        let ht = schedSample > 0 ? SynthEngine.shared.hostTime(forSample: schedSample) : 0
        MIDIEngine.shared.noteOn(note: note, velocity: vel, channel: ch, dest: dest, hostTime: ht)
        if pendingGateId != 0 {
            midiGateNotes[pendingGateId, default: []].append((note, ch, dest))
        } else {
            // One-shot: off 90% of a step after the (scheduled) on, stamped to the same grid.
            let offAt = schedBase + Int64(samplesPerStep * 0.9)
            let wallDelay = max(0.05, Double(offAt - SynthEngine.shared.sampleTime())
                                    / SynthEngine.shared.currentSampleRate - 0.005)
            DispatchQueue.main.asyncAfter(deadline: .now() + wallDelay) {
                MIDIEngine.shared.noteOff(note: note, channel: ch, dest: dest,
                                          hostTime: SynthEngine.shared.hostTime(forSample: offAt))
            }
        }
    }
    private func midiReleaseGate(_ gid: Int, atSample: Int64 = 0) {
        let ht = atSample > 0 ? SynthEngine.shared.hostTime(forSample: atSample) : 0
        for n in midiGateNotes.removeValue(forKey: gid) ?? [] {
            MIDIEngine.shared.noteOff(note: n.note, channel: n.ch, dest: n.dest, hostTime: ht)
        }
    }
    /// External all-notes-off for a MIDI OUT track (transport stop, engine/channel/dest changes).
    func midiPanic(_ t: Int) {
        MIDIEngine.shared.allNotesOff(channel: midiOutChannel[t], dest: midiOutDest[t])
    }

    // ---- live hold-length recording ----
    // A recorded note's gate lives exactly as long as the pad is held. We key the measurement by
    // the gateId opened for that press (set in `pendingGateId` while the note is recorded), so any
    // release path — pad up, MIDI note-off, transport stop — finalizes the correct step's length.
    private struct RecordHold { var track: Int; var step: Int; var isChord: Bool; var start: Date
                                var row: Int? = nil }   // nil = every note on the step (pads/chords)
    private var recordHolds: [Int: RecordHold] = [:]
    private var seqGateIds: [Int] = []              // sequencer-opened gates, released on stop

    /// Begin measuring a hold for the note/chord just recorded onto `step` under the current gate.
    private func beginRecordHold(track: Int, step: Int, isChord: Bool, row: Int? = nil) {
        guard recording, pendingGateId != 0 else { return }
        recordHolds[pendingGateId] = RecordHold(track: track, step: step, isChord: isChord, start: Date(),
                                                row: row)
    }

    /// On release, convert elapsed real time into whole steps and stamp the step's gate length.
    private func finalizeRecordHold(_ gid: Int) {
        guard let h = recordHolds.removeValue(forKey: gid) else { return }
        let steps = Int((Date().timeIntervalSince(h.start) / (stepMs / 1000.0)).rounded())
        let len = max(1, min(seqLength[h.track], steps))
        if h.isChord {
            if h.step < 64 { progressionHolder[h.step]?.hold = len }
            chordTrackProgression[h.track]?[h.step]?.hold = len
        } else {
            if let r = h.row { seqGate[h.track][r][h.step] = len }   // one strum pluck: only its own row
            else { for r in 0..<8 where seqs[h.track][r][h.step] { seqGate[h.track][r][h.step] = len } }
        }
    }

    /// Pitched (melodic/chord): VARISPEED off the sample's root MIDI — pitch+length move together (B1).
    func triggerSamplePitched(track t: Int, freq: Double, level: Double = 0.8) {
        guard trackEngine[t] == 2, trackHasSample(t) else { return }
        let native = SynthEngine.shared.samplerIsNative
        // Absolute MIDI note: zones (and the single sample's root) turn it into a pitch ratio inside the engine.
        let note = Int(round(12.0 * log2(freq / 440.0) + 69.0))
        var finalLevel = native ? level : (sampleFor(trackSampleIds[t][0])?.gain ?? 1) * level
        var shift = 0
        if let fx = activePerfFx, activePerfFxTrack == t {
            switch fx {
            case 0: finalLevel = 0.0                      // Mute
            case 1: finalLevel *= 0.15                    // Gate
            case 6: shift = -12                           // Pitch down
            case 7: shift = 12                            // Pitch up
            default: break
            }
        }
        if native {
            SynthEngine.shared.samplerNoteOn(track: t, note: note + shift, velocity: level, level: finalLevel,
                                             gateId: pendingGateId, drum: false, atSample: schedSample)
        } else {
            SynthEngine.shared.triggerSamplerMelodicOn(track: t, note: note + shift, level: finalLevel, gateId: pendingGateId)
        }
    }

    /// Snap an absolute semitone offset (from root) to the nearest scale degree, so a chromatic
    /// pad can still be picked-and-placed onto the scale-degree sequencer.
    func nearestDegree(semitoneFromRoot s: Int) -> Int {
        let iv = Theory.scales[scale] ?? Theory.scales["Minor"]!
        let oct = Int(floor(Double(s) / 12.0))
        let within = ((s % 12) + 12) % 12
        var bestI = 0, bestD = 99
        for (i, v) in iv.enumerated() where abs(v - within) < bestD { bestD = abs(v - within); bestI = i }
        return oct * iv.count + bestI
    }

    // ---- pattern bank ----
    private func emptySeqs() -> [[[Bool]]] {
        Array(repeating: Array(repeating: Array(repeating: false, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    }
    private func emptyOcts() -> [[[Int]]] {
        Array(repeating: Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    }
    private func defaultVels() -> [[[Double]]] {
        Array(repeating: Array(repeating: Array(repeating: 0.7, count: 64), count: AppState.laneRows), count: AppState.trackCount)
    }
    /// Park the live grid's per-step detail in slot `i` / bring slot `i`'s back (defaults if new).
    private func storeStepDetail(_ i: Int) {
        patternVels[i] = seqVel; patternNudges[i] = seqNudge
        patternGates[i] = seqGate; patternConds[i] = seqStepCond
        patternChords[i] = chordTrackProgression
        patternSemis[i] = seqSemi
    }
    private func recallStepDetail(_ i: Int) {
        seqVel = patternVels[i] ?? defaultVels()
        seqNudge = patternNudges[i] ?? emptyOcts()
        seqGate = patternGates[i] ?? emptyOcts()
        seqStepCond = patternConds[i] ?? emptyOcts()
        chordTrackProgression = patternChords[i] ?? Array(repeating: nil, count: AppState.trackCount)
        seqSemi = patternSemis[i] ?? emptyOcts()
    }
    /// Reset the per-step detail of track `t` (every step) — used by clears, so a note placed
    /// later on a cleared step doesn't inherit a stale length / nudge / condition / velocity.
    private func resetStepDetail(track t: Int) {
        seqVel[t] = Array(repeating: Array(repeating: 0.7, count: 64), count: AppState.laneRows)
        seqNudge[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        seqGate[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        seqStepCond[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
        seqSemi[t] = Array(repeating: Array(repeating: 0, count: 64), count: AppState.laneRows)
    }
    // MARK: - Lane-row migration (8 → 16 rows per track)

    /// Widen one [track][row][step] array to `laneRows` rows. A legacy drum track that was showing bank 2
    /// stored voices 8…15 in rows 0…7, so its rows move up.
    private func widenRows<T>(_ a: [[[T]]], fill: T, shift: [Bool]) -> [[[T]]] {
        (0..<a.count).map { t in
            let rows = a[t]
            guard rows.count < AppState.laneRows else { return rows }
            let empty = Array(repeating: fill, count: rows.first?.count ?? 64)
            let pad = Array(repeating: empty, count: AppState.laneRows - rows.count)
            return (t < shift.count && shift[t]) ? pad + rows : rows + pad
        }
    }
    private func widenLanes<T>(_ a: [[T]], fill: T, shift: [Bool]) -> [[T]] {
        (0..<a.count).map { t in
            let lanes = a[t]
            guard lanes.count < AppState.laneRows else { return lanes }
            let pad = Array(repeating: fill, count: AppState.laneRows - lanes.count)
            return (t < shift.count && shift[t]) ? pad + lanes : lanes + pad
        }
    }
    func migrateLaneRows(shiftToUpperBank shift: [Bool]) {
        seqs = widenRows(seqs, fill: false, shift: shift)
        seqOct = widenRows(seqOct, fill: 0, shift: shift)
        seqVel = widenRows(seqVel, fill: 0.7, shift: shift)
        seqNudge = widenRows(seqNudge, fill: 0, shift: shift)
        seqGate = widenRows(seqGate, fill: 0, shift: shift)
        seqSemi = widenRows(seqSemi, fill: 0, shift: shift)
        seqStepCond = widenRows(seqStepCond, fill: 0, shift: shift)
        patterns = patterns.map { $0.map { widenRows($0, fill: false, shift: shift) } }
        patternOcts = patternOcts.map { $0.map { widenRows($0, fill: 0, shift: shift) } }
        patternVels = patternVels.map { $0.map { widenRows($0, fill: 0.7, shift: shift) } }
        patternNudges = patternNudges.map { $0.map { widenRows($0, fill: 0, shift: shift) } }
        patternGates = patternGates.map { $0.map { widenRows($0, fill: 0, shift: shift) } }
        patternConds = patternConds.map { $0.map { widenRows($0, fill: 0, shift: shift) } }
        patternSemis = patternSemis.map { $0.map { widenRows($0, fill: 0, shift: shift) } }
        euclidHits = widenLanes(euclidHits, fill: -1, shift: shift)
        euclidRot = widenLanes(euclidRot, fill: 0, shift: shift)
        drumProb = widenLanes(drumProb, fill: DrumLaneProb(), shift: shift)
    }

    // MARK: - Patterns, chain & song

    func selectPattern(_ i: Int) {
        patterns[activePattern] = seqs
        patternOcts[activePattern] = seqOct
        storeStepDetail(activePattern)
        seqs = patterns[i] ?? emptySeqs()
        seqOct = patternOcts[i] ?? emptyOcts()
        recallStepDetail(i)
        activePattern = i
        resetGenerativeRun(keepLoops: true)      // a new pattern starts its own drift, cycles and '1ST' (legacy homes are kept per pattern)
        pruneChordSources()                      // the new pattern's chord tracks decide what harmony there is
        resetFollowMemory()
    }
    // Pattern clipboard: COPY grabs the current pattern, PASTE overwrites the current pattern
    // (switch patterns between the two to duplicate). Paste is undoable via the single-level undo.
    private var patternClipboard: (seqs: [[[Bool]]], octs: [[[Int]]],
                                   vel: [[[Double]]], nudge: [[[Int]]], gate: [[[Int]]], cond: [[[Int]]],
                                   chords: [[ChordRef?]?], semi: [[[Int]]])? = nil
    func copyPattern() {
        patternClipboard = (seqs, seqOct, seqVel, seqNudge, seqGate, seqStepCond, chordTrackProgression, seqSemi)
        showOverlay("PTRN \(activePattern + 1)", "COPIED")
    }
    func pastePattern() {
        guard let clip = patternClipboard else { showOverlay("PASTE", "COPY FIRST"); return }
        captureUndoSnapshot(); touchAuthoredAll()
        seqs = clip.seqs
        seqOct = clip.octs
        seqVel = clip.vel; seqNudge = clip.nudge; seqGate = clip.gate; seqStepCond = clip.cond
        chordTrackProgression = clip.chords
        seqSemi = clip.semi
        showOverlay("PTRN \(activePattern + 1)", "PASTED")
    }
    var patternClipboardFull: Bool { patternClipboard != nil }

    func patternHasData(_ i: Int) -> Bool {
        let p = (i == activePattern) ? seqs : patterns[i]
        guard let p = p else { return false }
        for t in p { for r in t { if r.contains(true) { return true } } }
        return false
    }

    // ======================================================
    //  v5 Phase 1 — Song chain helpers
    // ======================================================
    /// Master loop length (steps) of the current pattern = the longest track, so every
    /// track completes at least one cycle before the song advances.
    func chainMasterLen() -> Int { max(1, seqLength.max() ?? 16) }

    func toggleQueueRecording() {
        isQueueRecording.toggle()
        showOverlay("QUEUE", isQueueRecording ? "● REC CHAIN" : "OFF")
    }

    /// Append a pattern to the chain (silent — no beep, no flash). Called when a PTRN slot is
    /// tapped while queue recording is on; the current pattern keeps playing underneath.
    func queuePattern(_ i: Int) {
        guard i >= 0, i < 16 else { return }
        songChain.append(i)
        chainCursor = songChain.count - 1
    }

    /// Loop-boundary transport: advance to the next pattern in the chain (wrap to start at the end).
    private func advanceAtLoopBoundary() {
        guard !songChain.isEmpty else { chainPlayingIndex = -1; return }
        if currentChainIndex >= songChain.count { currentChainIndex = 0 }   // wrap to chain start
        let pid = songChain[currentChainIndex]
        loadChainPattern(pid)
        chainPlayingIndex = currentChainIndex
        currentChainIndex += 1
        chainBarLen = chainMasterLen()
    }

    /// Load a pattern for chain/bounce playback and restart every track's playhead so the new
    /// pattern begins cleanly on its downbeat.
    private func loadChainPattern(_ pid: Int) {
        selectPattern(pid)
        patternVisitBase = loopCount                // the chain starts the new pattern on its downbeat: that loop IS the first of the visit
        playCol = Array(repeating: -1, count: AppState.trackCount)
        pingDir = Array(repeating: 1, count: AppState.trackCount)
    }

    // ---- chain editing (non-destructive, touch-native) ----
    func chainSetStep(_ idx: Int, pattern: Int) {
        guard idx >= 0, idx < songChain.count else { return }
        songChain[idx] = max(0, min(15, pattern))
    }
    func chainDeleteStep(_ idx: Int) {
        guard idx >= 0, idx < songChain.count else { return }
        songChain.remove(at: idx)
        chainCursor = max(0, min(chainCursor, songChain.count - 1))
    }
    func chainInsertStep(after idx: Int) {
        let pat = (idx >= 0 && idx < songChain.count) ? songChain[idx] : (songChain.last ?? activePattern)
        let at = min(songChain.count, idx + 1)
        songChain.insert(pat, at: at)
        chainCursor = at
    }
    func chainAppend(_ pattern: Int) { songChain.append(max(0, min(15, pattern))); chainCursor = songChain.count - 1 }
    func clearChain() {
        songChain.removeAll(); currentChainIndex = 0; chainPlayingIndex = -1; chainCursor = 0
        showOverlay("CHAIN", "CLEARED")
    }

    // ======================================================
    //  v5 Phase 3 — single-level undo
    // ======================================================
    /// Snapshot the pattern grid before a destructive action. One level only — a new snapshot
    /// replaces the old. Arrays are value types, so a plain copy is a deep copy.
    func captureUndoSnapshot(includeLengths: Bool = false) {
        undoStack.append(UndoSnap(pattern: activePattern, seqs: seqs, octs: seqOct, vel: seqVel, nudge: seqNudge, gate: seqGate,
                                  cond: seqStepCond, chords: chordTrackProgression, semi: seqSemi, lengths: includeLengths ? seqLength : []))
        if undoStack.count > 16 { undoStack.removeFirst(undoStack.count - 16) }
        undoAvailable = true
    }
    /// A new session / project: no undo points survive.
    func clearUndoHistory() { undoStack = []; undoAvailable = false }
    func undo() {
        undoStack.removeAll { $0.pattern != activePattern }          // a snapshot of another pattern must never be pasted over this one
        guard let s = undoStack.popLast() else { undoAvailable = false; showOverlay("UNDO", "NOTHING TO UNDO"); return }
        seqs = s.seqs; seqOct = s.octs
        seqVel = s.vel; seqNudge = s.nudge; seqGate = s.gate; seqStepCond = s.cond
        chordTrackProgression = s.chords
        seqSemi = s.semi
        if s.lengths.count == AppState.trackCount { seqLength = s.lengths }
        else if !s.lengths.isEmpty { seqLength = fitTracks(s.lengths, seqLength) }      // an eight-track undo point (never from this build, but cheap to honour)
        touchAuthoredAll()
        undoAvailable = !undoStack.isEmpty
        showOverlay("UNDO", undoStack.isEmpty ? "RESTORED" : "RESTORED · \(undoStack.count) MORE")
    }

    // ======================================================
    //  v5 Phase 2 — bounce / export
    // ======================================================
    private var documentsURL: URL { appDocumentsDirectory() }

    // MARK: - Bounce to WAV

    func startBounce() {
        guard !isBouncing else { return }
        // Render from song start: the whole chain, or the current pattern if there is no chain.
        bouncePatternList = songChain.isEmpty ? [activePattern] : songChain
        let masterLen = chainMasterLen()
        bounceStepsTotal = max(1, bouncePatternList.count * masterLen)
        bounceStepsDone = 0
        bounceIndex = 0
        bounceStepInPattern = 0
        bounceProgress = 0
        bounceDone = false
        bounceTailing = false
        lastBounceFileURL = nil

        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd_HHmmss"
        let filename = "Polyharmonicon_\(fmt.string(from: Date())).wav"
        let url = documentsURL.appendingPathComponent(filename)
        guard SynthEngine.shared.beginCapture(to: url) else {
            showOverlay("BOUNCE", "FILE ERROR"); return
        }
        lastBounceFileURL = url
        isBouncing = true

        // Start transport from the first pattern in the list, fresh playheads.
        loadChainPattern(bouncePatternList[0])
        chainBarLen = masterLen
        SynthEngine.shared.start()
        playing = true
        playCol = Array(repeating: -1, count: AppState.trackCount)
        pingDir = Array(repeating: 1, count: AppState.trackCount)
        loopCount = Array(repeating: 0, count: AppState.trackCount)
        resetGenerativeRun(keepLoops: false)
        ptick = 0
        nextStepSample = Double(SynthEngine.shared.sampleTime())
                       + clockLookahead * SynthEngine.shared.currentSampleRate
        tick()                                     // arms the one-shot chain (bounce rides the same clock)
    }

    /// One sequencer step while bouncing — fires the pattern, counts progress, advances patterns,
    /// and triggers the tail/finalize when the song has played through once.
    private func bounceStep() {
        step()
        bounceStepsDone += 1
        bounceProgress = min(1.0, Double(bounceStepsDone) / Double(bounceStepsTotal))
        bounceStepInPattern += 1
        if bounceStepInPattern >= chainBarLen {
            bounceStepInPattern = 0
            bounceIndex += 1
            if bounceIndex >= bouncePatternList.count {
                finishBouncePlayback()
            } else {
                loadChainPattern(bouncePatternList[bounceIndex])
                chainBarLen = chainMasterLen()
            }
        }
    }

    /// Stop generating notes, let the FX tails ring into the capture, then finalize the file.
    private func finishBouncePlayback() {
        guard !bounceTailing else { return }
        bounceTailing = true
        timer?.cancel(); timer = nil
        releaseAllChordGates()                      // held chords decay into the bounce tail
        playing = false
        playCol = Array(repeating: -1, count: AppState.trackCount)
        bounceProgress = 1.0
        bounceTailStart = Date()
        pollBounceTail()
    }

    /// The tail lasts as long as the music does: finish once the capture has been below −70 dBFS
    /// for 0.4 s (reverb/delay rung out), never before 0.5 s, never after 12 s (a latched texture
    /// or drone would otherwise hold it open forever). Was a fixed 1.6 s that chopped long tails.
    private var bounceTailStart = Date.distantPast
    private func pollBounceTail() {
        guard isBouncing, bounceTailing else { return }
        let elapsed = Date().timeIntervalSince(bounceTailStart)
        if (elapsed >= 0.5 && SynthEngine.shared.captureQuietSeconds >= 0.4) || elapsed >= 12 {
            finalizeBounce(); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.pollBounceTail() }
    }

    private func finalizeBounce() {
        guard isBouncing else { return }            // cancelled during the tail — nothing to finalize
        let ok = SynthEngine.shared.endCapture()
        isBouncing = false
        bounceTailing = false
        if ok {
            bounceDone = true
            showOverlay("BOUNCE", "COMPLETE")
        } else {
            // A write failed (usually a full disk): don't hand the user a truncated file as done.
            if let url = lastBounceFileURL { try? FileManager.default.removeItem(at: url) }
            lastBounceFileURL = nil
            bounceDone = false
            showOverlay("BOUNCE", "WRITE FAILED · DISK FULL?")
        }
    }

    func cancelBounce() {
        guard isBouncing else { return }
        timer?.cancel(); timer = nil
        releaseAllChordGates()
        playing = false
        playCol = Array(repeating: -1, count: AppState.trackCount)
        SynthEngine.shared.endCapture()
        if let url = lastBounceFileURL { try? FileManager.default.removeItem(at: url) }
        lastBounceFileURL = nil
        isBouncing = false
        bounceTailing = false
        bounceDone = false
        bounceProgress = 0
        showOverlay("BOUNCE", "CANCELLED")
    }

    func shareBounce() { if lastBounceFileURL != nil { showShareSheet = true } }

    // ---- project save/load ----
    // ---- project slots ----
    // Eight numbered projects as files in Documents/Projects (hardware-style PROJ 1–8).
    // The pre-slot single project (UserDefaults blob) migrates into slot 1 on first load.
    // MARK: - Persistence (projects & sound presets)

    @Published var projectSlot: Int =
        min(7, max(0, UserDefaults.standard.integer(forKey: "polyharmonicon.projectSlot")))
    /// The slot the in-memory working state belongs to: set when a slot is restored/loaded or
    /// saved into, nil while the state belongs to no slot (a cold launch whose slot failed to
    /// load). Background autosave writes only here — never to whatever slot the menu cursor is
    /// browsing, and never at all before a launch restore, so the default power-on state can't
    /// overwrite a saved project.
    private var ownedProjectSlot: Int? = nil
    private var didRestoreAtLaunch = false

    private var projectsDirURL: URL {
        let dir = documentsURL.appendingPathComponent("Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func projectFileURL(_ slot: Int) -> URL {
        projectsDirURL.appendingPathComponent("project_\(slot + 1).json")
    }
    func projectSlotHasData(_ slot: Int) -> Bool {
        FileManager.default.fileExists(atPath: projectFileURL(slot).path)
    }
    func cycleProjectSlot() {
        projectSlot = (projectSlot + 1) % 8
        UserDefaults.standard.set(projectSlot, forKey: "polyharmonicon.projectSlot")
        showOverlay("PROJECT", "SLOT \(projectSlot + 1)\(projectSlotHasData(projectSlot) ? "" : " · EMPTY")")
    }

    /// Power-on: bring back the last working slot, like hardware surviving a power cycle.
    func restoreProjectAtLaunch() {
        guard !didRestoreAtLaunch else { return }
        didRestoreAtLaunch = true
        let hasLegacy = projectSlot == 0 && UserDefaults.standard.data(forKey: "polyharmonicon.project") != nil
        if !projectSlotHasData(projectSlot) && !hasLegacy {
            ownedProjectSlot = projectSlot          // fresh state for a fresh slot
            return
        }
        if loadProject() { showOverlay("PROJECT", "SLOT \(projectSlot + 1) RESTORED") }
    }

    /// Background / side-effect save: silent on success, and only into the slot this state
    /// belongs to (see `ownedProjectSlot`). Runs synchronously under a background-task grant, so a
    /// save triggered by leaving the app can't be cut off by suspension mid-write.
    func autosaveProject() {
        guard let slot = ownedProjectSlot else { return }
#if canImport(UIKit)
        let app = UIApplication.shared
        let task = app.beginBackgroundTask(withName: "Polyharmonicon autosave")
        writeProject(to: slot)
        if task != .invalid { app.endBackgroundTask(task) }
#else
        writeProject(to: slot)
#endif
    }

    /// Crash insurance: a few seconds after the transport stops (and stays stopped), save the
    /// working state. The snapshot is taken here (value copies, instant); encoding + writing a
    /// full project (~80 ms, ~1 MB) happens off the main thread so pads never hitch.
    private let saveQueue = DispatchQueue(label: "polyharmonicon.idle-autosave", qos: .utility)
    private var idleSaveToken = 0
    private func scheduleIdleAutosave() {
        idleSaveToken &+= 1
        let token = idleSaveToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, token == self.idleSaveToken, !self.playing, !self.isBouncing,
                  let slot = self.ownedProjectSlot else { return }
            let snap = self.makeSnapshot()
            let dir = self.projectsDirURL
            self.saveQueue.async {
                do { try ProjectFileStore(directory: dir).save(snap, slot: slot) }
                catch {
                    DispatchQueue.main.async { self.showOverlay("PROJECT", "AUTOSAVE FAILED") }
                    print("Idle autosave failed: \(error)")
                }
            }
        }
    }

    /// Explicit SAVE into the selected slot. Returns false (with the reason on the display) when
    /// nothing was written.
    @discardableResult
    func saveProject() -> Bool {
        writeProject(to: projectSlot)
    }

    @discardableResult
    private func writeProject(to slot: Int) -> Bool {
        let snap = makeSnapshot()
        let dir = projectsDirURL
        do {
            // Same serial queue as the idle autosave, so two saves never touch a slot at once.
            try saveQueue.sync { _ = try ProjectFileStore(directory: dir).save(snap, slot: slot) }
            ownedProjectSlot = slot
            return true
        } catch {
            switch error {
            case ProjectPersistenceError.corrupt, ProjectPersistenceError.unreadable:
                showOverlay("PROJECT", "SAVE BLOCKED · SLOT \(slot + 1) CORRUPT")
                print("Refusing to overwrite unreadable project: \(error)")
            case ProjectPersistenceError.encoding:
                showOverlay("PROJECT", "SAVE FAILED · INVALID DATA")
                print("Project encode failed: \(error)")
            case ProjectPersistenceError.recoveryCopy:
                showOverlay("PROJECT", "SAVE FAILED · RECOVERY ERROR")
                print("Project recovery copy failed: \(error)")
            default:
                showOverlay("PROJECT", "SAVE FAILED · FILE ERROR")
                print("Project write failed: \(error)")
            }
            return false
        }
    }

    /// Everything a project file holds, captured from the live state (value copies).
    private func makeSnapshot() -> ProjectSnapshot {
        var snap = ProjectSnapshot(
            seqs: seqs, patterns: patterns, patternOcts: patternOcts, activePattern: activePattern,
            seqLength: seqLength, seqPlayDir: seqPlayDir, seqProb: seqProb, padOctave: padOctave,
            vol: vol, pan: pan, muted: muted, soloed: soloed, follow: follow,
            bpm: bpm, root: root, scale: scale, trackTypes: trackTypes, strumMode: strumMode,
            tracks: tracks, drumParams: drumParams, fxChains: fxChains, fxLFOs: fxLFOs, synthLFOs: synthLFOs,
            metronome: metronome, countIn: countIn,
            seqVel: seqVel, seqOct: seqOct, seqNudge: seqNudge, seqGate: seqGate,
            seqStepCond: seqStepCond, seqMutReset: seqMutReset, probTime: probTime,
            dicePeriod: dicePeriod, projectSeed: projectSeed,
            euclidHits: euclidHits, euclidRot: euclidRot,
            probTrig: probTrig, probVelocity: probVelocity, probOctave: probOctave,
            probNote: probNote, probRatchet: probRatchet, seqCondition: seqCondition,
            seqMutation: seqMutation, drumProb: drumProb,
            seqPolyMode: seqPolyMode, stepRecordActive: stepRecordActive,
            lockedScaleRows: lockedScaleRows, progressionHolder: progressionHolder,
            chordTrackProgression: chordTrackProgression,
            stripMode: stripMode,
            chordVoiceLead: chordVoiceLead, chordSustain: chordSustain, chordStrum: chordStrum,
            chordPadSilent: chordPadSilent,
            sampleLibrary: sampleLibrary, trackSampleIds: trackSampleIds,
            trackEngine: trackEngine, oscType: oscType, oscWavetable: oscWavetable,
            oscScanPos: oscScanPos, embeddedTables: tablesUsedByProject(),
            oscUnison: oscUnison, oscWtMotion: oscWtMotion, oscWtMotionRate: oscWtMotionRate,
            filtEnvAmt: filtEnvAmt, filtEnvDec: filtEnvDec, velFilt: velFilt, velAmp: velAmp,
            arpMode: arpMode, arpRate: arpRate, arpRange: arpRange, arpGate: arpGate,
            arpPulse: arpPulse, arpChance: arpChance, arpAccent: arpAccent, arpSpice: arpSpice,
            songChain: songChain,
            granGrainSize: granGrainSize, granDensity: granDensity,
            granFeedback: granFeedback, granPitchRand: granPitchRand,
            granMode: granMode, granReverse: granReverse,
            granSpray: granSpray, granAttack: granAttack, granRelease: granRelease,
            granMix: granMix,
            granJitter: granJitter, granWidth: granWidth, granRate: granRate,
            granWindow: granWindow, granFilter: granFilter, granScatter: granScatter,
            texturePreset: texturePreset,
            texAutoTarget: texAutoTarget, texAutoSteps: texAutoSteps,
            fmParams: fmParams,
            drumShowSamples: drumShowSamples,
            drumFxTarget: drumFxTarget,
            followMode: followMode,
            workspaceMode: workspaceMode,
            drumSeqBank: drumSeqBank,
            midiOutChannel: midiOutChannel, midiOutDest: midiOutDest,
            midiOutTranspose: midiOutTranspose, midiOutVel: midiOutVel,
            midiOutProgram: midiOutProgram)
        snap.trackZones = trackZones; snap.samplerVelFade = samplerVelFade; snap.samplerLegacy = samplerLegacy
        snap.granSynthEra = true   // this save knows melodic GRAN; loads must not force it to texture
        snap.subVoice = subVoice; snap.subDrive = subDrive; snap.subDetune = subDetune
        snap.wtVoice = wtVoice; snap.wvScanEnv = wvScanEnv; snap.wvVelScan = wvVelScan; snap.wvCharacter = wvCharacter
        snap.granSource = granSource
        snap.granFrozen = granFrozen
        snap.granVoice = granVoice; snap.qDens = qDens; snap.qGrain = qGrain; snap.qSpray = qSpray; snap.qTime = qTime
        snap.qShift = qShift; snap.qChaos = qChaos; snap.qTone = qTone; snap.qVelPos = qVelPos; snap.qTouch = qTouch
        snap.strumDest = strumDest
        snap.droneParams = droneParams
        snap.seqSwing = seqSwing
        snap.seqSpread = seqSpread
        snap.chromatic = chromatic
        snap.oscMorph = oscMorph
        storeStepDetail(activePattern)          // the live grid is the active slot
        snap.patternVels = patternVels; snap.patternNudges = patternNudges; snap.nudgeUnit = AppState.nudgeUnit; snap.laneRows = AppState.laneRows
        snap.patternGates = patternGates; snap.patternConds = patternConds
        snap.patternChords = patternChords
        snap.seqSemi = seqSemi
        snap.patternSemis = patternSemis
        snap.driftEra = driftEra; snap.driftTether = driftTether; snap.genLock = genLock; snap.genRoleSel = genRoleSel
        snap.genComplexity = genComplexity; snap.genDensity = genDensity; snap.genSync = genSync; snap.generateCount = generateCount
        snap.pitchLoop = pitchLoop; snap.accentLoop = accentLoop; snap.deriveLink = deriveLink
        snap.trackCount = AppState.trackCount
        snap.pins = Dictionary(uniqueKeysWithValues: pins.filter { !$0.value.isEmpty }.map { (String($0.key), $0.value.sorted()) })
        return snap
    }

    /// The drawn (non-curated) tables any track currently references — embedded so the project is
    /// self-contained (Phase 4): moving/sharing it never loses a table.
    private func tablesUsedByProject() -> [Wavetable] {
        var ids = Set<Int>()
        for t in 0..<AppState.trackCount where trackEngine[t] == 1 { ids.insert(oscWavetable[t][0]); ids.insert(oscWavetable[t][1]) }
        return wavetableLibrary.filter { ids.contains($0.id) && !$0.isCurated }
    }
    // ============================================================
    //  Sound preset library (v13) — SOUND ▸ LIB page.
    //  Presets are one-file-per-sound JSON in Documents/SoundPresets;
    //  built over time, shared by every project slot.
    // ============================================================
    @Published var soundPresets: [SoundPreset] = []
    @Published var presetCursor = 0
    private var presetsLoaded = false
    private var libActionLatch = Set<Int>()   // one fire per encoder twist on the action slots

    private var presetsDirURL: URL {
        let dir = documentsURL.appendingPathComponent("SoundPresets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func presetFileURL(_ p: SoundPreset) -> URL {
        presetsDirURL.appendingPathComponent("\(p.id.uuidString).json")
    }

    func loadSoundPresetsIfNeeded() {
        guard !presetsLoaded else { return }
        presetsLoaded = true
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: presetsDirURL, includingPropertiesForKeys: nil)) ?? []
        var list: [SoundPreset] = []
        for u in urls where u.pathExtension == "json" {
            if let d = try? Data(contentsOf: u),
               let p = try? JSONDecoder().decode(SoundPreset.self, from: d) { list.append(p) }
        }
        soundPresets = list.sorted { $0.created < $1.created }
        presetCursor = max(0, soundPresets.count - 1)
    }

    var presetAtCursor: SoundPreset? {
        soundPresets.indices.contains(presetCursor) ? soundPresets[presetCursor] : nil
    }

    /// Engine/type tag shown in the library list and used for auto-naming.
    func presetTag(_ p: SoundPreset) -> String {
        switch p.type {
        case "drum":    return p.samples != nil ? "KIT" : "DRUM"
        case "texture": return "TEX"
        default:        return p.engine == 4 ? "LFM"
                             : AppState.engineNames[min(2, max(0, p.engine))]
        }
    }

    private func autoPresetName(_ t: Int) -> String {
        let label: String
        switch trackTypes[t] {
        case "drum":    label = trackHasSample(t) ? "KIT" : "DRUM"
        case "texture": label = "TEX"
        default:        label = trackEngine[t] == 4 ? "LFM"
                              : AppState.engineNames[min(2, max(0, trackEngine[t]))]
        }
        var n = soundPresets.filter { $0.name.hasPrefix(label) }.count + 1
        var name = String(format: "%@ %02d", label, n)
        while soundPresets.contains(where: { $0.name == name }) {
            n += 1; name = String(format: "%@ %02d", label, n)
        }
        return name
    }

    /// Snapshot the selected track's entire SOUND (engine, params, LFOs, insert FX,
    /// referenced samples + drawn tables) into a new library preset.
    func saveCurrentSoundPreset() {
        loadSoundPresetsIfNeeded()
        let t = track
        var p = SoundPreset(name: autoPresetName(t), type: trackTypes[t], engine: trackEngine[t])
        p.synth = tracks[t]
        p.filtEnvAmt = filtEnvAmt[t]; p.filtEnvDec = filtEnvDec[t]
        p.velFilt = velFilt[t]; p.velAmp = velAmp[t]
        p.subVoice = subVoice[t]; p.subDrive = subDrive[t]; p.subDetune = subDetune[t]
        p.wtVoice = wtVoice[t]; p.wvScanEnv = wvScanEnv[t]; p.wvVelScan = wvVelScan[t]; p.wvCharacter = wvCharacter[t]
        p.arpMode = arpMode[t]; p.arpRate = arpRate[t]; p.arpRange = arpRange[t]
        p.arpGate = arpGate[t]; p.arpPulse = arpPulse[t]; p.arpChance = arpChance[t]
        p.arpAccent = arpAccent[t]; p.arpSpice = arpSpice[t]
        p.synthLFOs = synthLFOs[t]
        p.fxChain = fxChains[t]
        p.fxLFOs = fxLFOs[t]
        if trackEngine[t] == 4 { p.fm = fmParams[t] }
        if trackEngine[t] == 1 {
            p.oscType = oscType[t]
            p.oscWavetable = oscWavetable[t]
            p.oscScanPos = oscScanPos[t]
            p.oscMorph = oscMorph[t]
            p.oscUnison = oscUnison[t]
            p.oscWtMotion = oscWtMotion[t]
            p.oscWtMotionRate = oscWtMotionRate[t]
            let ids = Set(oscWavetable[t])
            let drawn = wavetableLibrary.filter { ids.contains($0.id) && !$0.isCurated }
            if !drawn.isEmpty { p.embeddedTables = drawn }
        }
        if trackTypes[t] == "texture" || trackEngine[t] == 3 {
            p.granGrainSize = granGrainSize[t]; p.granDensity = granDensity[t]
            p.granJitter = granJitter[t];       p.granWidth = granWidth[t]
            p.granFeedback = granFeedback[t];   p.granPitchRand = granPitchRand[t]
            p.granSpray = granSpray[t];         p.granRate = granRate[t]
            p.granWindow = granWindow[t];       p.granFilter = granFilter[t]
            p.granAttack = granAttack[t];       p.granRelease = granRelease[t]
            p.granMix = granMix[t];             p.granScatter = granScatter[t]
            p.granMode = granMode[t];           p.granReverse = granReverse[t]
            p.texAutoTarget = texAutoTarget[t]
            p.granVoice = granVoice[t]; p.qDens = qDens[t]; p.qGrain = qGrain[t]; p.qSpray = qSpray[t]; p.qTime = qTime[t]
            p.qShift = qShift[t]; p.qChaos = qChaos[t]; p.qTone = qTone[t]; p.qVelPos = qVelPos[t]; p.qTouch = qTouch[t]
        }
        if trackTypes[t] == "drum" { p.drumParams = drumParams[t] }
        let usedIds = Set(trackSampleIds[t].compactMap { $0 })
        if !usedIds.isEmpty {
            p.samples = sampleLibrary.filter { usedIds.contains($0.id) }
            p.sampleSlots = trackSampleIds[t]
        }
        if !trackZones[t].isEmpty {
            let zIds = Set(trackZones[t].map { $0.sampleId })
            p.samples = sampleLibrary.filter { usedIds.contains($0.id) || zIds.contains($0.id) }
            p.sampleZones = trackZones[t]
        }
        if let d = try? JSONEncoder().encode(p) {
            try? d.write(to: presetFileURL(p), options: .atomic)
        }
        soundPresets.append(p)
        presetCursor = soundPresets.count - 1
        showOverlay("SOUND SAVED", p.name)
    }

    /// Apply a library preset to the selected track. Switches type/engine first
    /// (the reconfigurers), then overwrites params, then pushes everything live.
    func loadSoundPreset(_ p: SoundPreset) {
        let t = track
        if trackTypes[t] != p.type { setTrackType(t, p.type) }
        if p.type != "texture", trackEngine[t] != p.engine, p.engine != 3 {
            setTrackEngine(t, p.engine)
        }
        if let s = p.synth { tracks[t] = s }
        // Presets that predate the FILT page reset it to the legacy defaults (they were
        // saved when that sweep was the only behavior).
        filtEnvAmt[t] = p.filtEnvAmt ?? 17
        filtEnvDec[t] = p.filtEnvDec ?? 0
        velFilt[t] = p.velFilt ?? 0
        velAmp[t] = p.velAmp ?? 100
        // Presets saved before the ANALOG voice existed were voiced on the CLASSIC one.
        subVoice[t] = p.subVoice ?? 0
        subDrive[t] = p.subDrive ?? 40
        subDetune[t] = p.subDetune ?? 45
        // Presets saved before the FLOW voice existed were voiced on the CLASSIC wavetable voice.
        wtVoice[t] = p.wtVoice ?? 0
        wvScanEnv[t] = p.wvScanEnv ?? 50
        wvVelScan[t] = p.wvVelScan ?? 40
        wvCharacter[t] = p.wvCharacter ?? 0
        arpMode[t] = p.arpMode ?? 0
        arpRate[t] = p.arpRate ?? 3
        arpRange[t] = p.arpRange ?? 1
        arpGate[t] = p.arpGate ?? 55
        arpPulse[t] = p.arpPulse ?? 100
        arpChance[t] = p.arpChance ?? 100
        arpAccent[t] = p.arpAccent ?? 0
        arpSpice[t] = p.arpSpice ?? 0
        if arpMode[t] == 0 { arpClear(t) }
        if let fm = p.fm { fmParams[t] = fm; fmParams[t].fillMK2Defaults() }
        // drawn tables ride along — merge any the library doesn't have yet
        if let tables = p.embeddedTables, !tables.isEmpty {
            let have = Set(wavetableLibrary.map { $0.id })
            let missing = tables.filter { !have.contains($0.id) }
            if !missing.isEmpty {
                let at = (wavetableLibrary.lastIndex { $0.isCurated }).map { $0 + 1 } ?? 0
                wavetableLibrary.insert(contentsOf: missing, at: at)
                for wt in missing { wtDataCache[wt.id] = WavetableData(wt) }
            }
        }
        if let v = p.oscType { oscType[t] = v }
        if let v = p.oscWavetable {
            let fallback = wavetableLibrary.first?.id ?? 1
            oscWavetable[t] = v.map { wavetable($0) != nil ? $0 : fallback }
        }
        if let v = p.oscScanPos { oscScanPos[t] = v }
        if let v = p.oscMorph { oscMorph[t] = v }
        if let v = p.oscUnison { oscUnison[t] = v }
        if let v = p.oscWtMotion { oscWtMotion[t] = v }
        if let v = p.oscWtMotionRate { oscWtMotionRate[t] = v }
        if let v = p.granGrainSize { granGrainSize[t] = v }
        if let v = p.granDensity { granDensity[t] = v }
        if let v = p.granJitter { granJitter[t] = v }
        if let v = p.granWidth { granWidth[t] = v }
        if let v = p.granFeedback { granFeedback[t] = v }
        if let v = p.granPitchRand { granPitchRand[t] = v }
        if let v = p.granSpray { granSpray[t] = v }
        if let v = p.granRate { granRate[t] = v }
        if let v = p.granWindow { granWindow[t] = v }
        if let v = p.granFilter { granFilter[t] = v }
        if let v = p.granAttack { granAttack[t] = v }
        if let v = p.granRelease { granRelease[t] = v }
        if let v = p.granMix { granMix[t] = v }
        if let v = p.granScatter { granScatter[t] = v }
        if let v = p.granMode { granMode[t] = v }
        if let v = p.granReverse { granReverse[t] = v }
        if let v = p.texAutoTarget { texAutoTarget[t] = v }
        // nil = a preset saved before the QUANTA voice existed: it loads CLASSIC and sounds as saved
        granVoice[t] = p.granVoice ?? 0
        if let v = p.qDens { qDens[t] = v }
        if let v = p.qGrain { qGrain[t] = v }
        if let v = p.qSpray { qSpray[t] = v }
        if let v = p.qTime { qTime[t] = v }
        if let v = p.qShift { qShift[t] = v }
        if let v = p.qChaos { qChaos[t] = v }
        if let v = p.qTone { qTone[t] = v }
        if let v = p.qVelPos { qVelPos[t] = v }
        if let v = p.qTouch { qTouch[t] = v }
        if var dp = p.drumParams {
            if dp.count < 16 { dp += (dp.count..<16).map { _ in DrumRawParams() } }
            drumParams[t] = dp
        }
        // samples: merge missing into this project's library, then point the slots at them
        if let smp = p.samples {
            for s in smp where sampleFor(s.id) == nil { sampleLibrary.append(s) }
        }
        if let slots = p.sampleSlots { trackSampleIds[t] = slots }
        trackZones[t] = p.sampleZones ?? []
        if let l = p.synthLFOs { synthLFOs[t] = l }
        if let fx = p.fxChain { fxChains[t] = Array(fx.prefix(6)) + (min(fx.count, 6)..<6).map { _ in FXSlotConfig() } }
        if let fl = p.fxLFOs { fxLFOs[t] = Array(fl.prefix(6)) + (min(fl.count, 6)..<6).map { _ in LFOConfig() } }
        objectWillChange.send()
        pushGains(); pushPan(); pushMorph(); pushFM(); pushFX()
        pushGranularBuffer(t); pushGranular()
        showOverlay("SOUND", p.name)
    }

    func deleteSoundPresetAtCursor() {
        loadSoundPresetsIfNeeded()
        guard soundPresets.indices.contains(presetCursor) else { return }
        let p = soundPresets.remove(at: presetCursor)
        try? FileManager.default.removeItem(at: presetFileURL(p))
        presetCursor = min(presetCursor, max(0, soundPresets.count - 1))
        showOverlay("SOUND DELETED", p.name)
    }

    /// One-shot encoder actions (LOAD/SAVE/DELETE): fire once when the twist crosses
    /// up past 55, re-arm when it falls back under 15 (a fresh twist starts near 0
    /// because these slots always read back 0).
    func libAction(_ i: Int, _ nb: Double, _ fire: () -> Void) {
        if nb > 55 {
            if !libActionLatch.contains(i) { libActionLatch.insert(i); fire() }
        } else if nb < 15 {
            libActionLatch.remove(i)
        }
    }

    /// Load the selected slot. Returns true only when the working state was replaced from disk;
    /// an empty, unreadable or corrupt slot leaves the current state (and its owner slot) intact.
    @discardableResult
    func loadProject() -> Bool {
        let url = projectFileURL(projectSlot)
        let fileExists = FileManager.default.fileExists(atPath: url.path)
        let data: Data
        let migratingLegacy: Bool
        if fileExists {
            do {
                data = try Data(contentsOf: url)
                migratingLegacy = false
            } catch {
                showOverlay("PROJECT", "SLOT \(projectSlot + 1) UNREADABLE")
                print("Project read failed: \(error)")
                return false
            }
        } else if projectSlot == 0, let legacy = UserDefaults.standard.data(forKey: "polyharmonicon.project") {
            data = legacy
            migratingLegacy = true
        } else {
            showOverlay("PROJECT", "SLOT \(projectSlot + 1) EMPTY")
            return false
        }

        let s: ProjectSnapshot
        do {
            s = try JSONDecoder().decode(ProjectSnapshot.self, from: data)
        } catch {
            showOverlay("PROJECT", "SLOT \(projectSlot + 1) CORRUPT")
            print("Project decode failed: \(error)")
            return false
        }
        ownedProjectSlot = projectSlot
        if migratingLegacy {
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                showOverlay("PROJECT", "MIGRATION FAILED")
                print("Legacy project migration failed: \(error)")
            }
        }
        // A project saved before the sixteen-track build has eight of everything: those tracks load as tracks 1–8 untouched and
        // tracks 9–16 start as fresh, empty tracks (`fitTracks`). `savedTracks` also tells which key scheme `pins` was saved with.
        let savedTracks = s.trackCount ?? 8
        seqs = fitTracks(s.seqs, emptySeqs()); patterns = s.patterns.map { $0.map { fitTracks($0, emptySeqs()) } }; activePattern = s.activePattern
        patternOcts = (s.patternOcts ?? Array(repeating: nil, count: 16)).map { $0.map { fitTracks($0, emptyOcts()) } }
        seqLength = fitTracks(s.seqLength, Array(repeating: 64, count: AppState.trackCount)); seqPlayDir = fitTracks(s.seqPlayDir, Array(repeating: 0, count: AppState.trackCount))
        seqProb = fitTracks(s.seqProb, Array(repeating: 100, count: AppState.trackCount)); padOctave = fitTracks(s.padOctave, Array(repeating: 0, count: AppState.trackCount))
        seqPolyMode = fitTracks(s.seqPolyMode, Array(repeating: false, count: AppState.trackCount))
        stepRecordActive = fitTracks(s.stepRecordActive, Array(repeating: false, count: AppState.trackCount))
        latchedStep = nil
        vol = fitTracks(s.vol, AppState.defaultVol); pan = fitTracks(s.pan, Array(repeating: 50, count: AppState.trackCount))
        muted = fitTracks(s.muted, Array(repeating: false, count: AppState.trackCount)); soloed = fitTracks(s.soloed, Array(repeating: false, count: AppState.trackCount))
        follow = fitTracks(s.follow, Array(repeating: false, count: AppState.trackCount))
        followMode = fitTracks(s.followMode, Array(repeating: 0, count: AppState.trackCount)).map { min(2, max(0, $0)) }
        bpm = s.bpm; root = s.root; scale = s.scale
        trackTypes = fitTracks(s.trackTypes, AppState.defaultTrackTypes); strumMode = fitTracks(s.strumMode, Array(repeating: false, count: AppState.trackCount))
        tracks = fitTracks(s.tracks, (0..<AppState.trackCount).map { _ in TrackSynth() })
        var loadedDrumParams = fitTracks(s.drumParams, (0..<AppState.trackCount).map { _ in (0..<16).map { _ in DrumRawParams() } })
        for t in 0..<loadedDrumParams.count {
            if loadedDrumParams[t].count < 16 {
                loadedDrumParams[t] += (loadedDrumParams[t].count..<16).map { _ in DrumRawParams() }
            }
        }
        drumParams = loadedDrumParams
        drumSeqBank = Array(repeating: 0, count: AppState.trackCount)
        fxChains = fitTracks(s.fxChains, (0..<AppState.trackCount).map { _ in (0..<6).map { _ in FXSlotConfig() } })
            .map { chain in Array(chain.prefix(6)) + (min(chain.count, 6)..<6).map { _ in FXSlotConfig() } }
        fxLFOs = fitTracks(s.fxLFOs, (0..<AppState.trackCount).map { _ in (0..<6).map { _ in LFOConfig() } })
            .map { bank in Array(bank.prefix(6)) + (min(bank.count, 6)..<6).map { _ in LFOConfig() } }
        synthLFOs = fitTracks(s.synthLFOs, (0..<AppState.trackCount).map { _ in (0..<3).map { _ in LFOConfig() } })
        metronome = s.metronome ?? false; countIn = s.countIn ?? true
        seqVel = fitTracks(s.seqVel, defaultVels())
        seqOct = fitTracks(s.seqOct, emptyOcts())
        seqNudge = fitTracks(s.seqNudge, emptyOcts())
        let nudgeScale = s.nudgeUnit == nil ? AppState.nudgeUnit : 1          // legacy saves stored whole percents
        if nudgeScale != 1 { seqNudge = seqNudge.map { $0.map { $0.map { $0 * nudgeScale } } } }
        seqGate = fitTracks(s.seqGate, emptyOcts())
        seqStepCond = fitTracks(s.seqStepCond, emptyOcts())
        seqSemi = fitTracks(s.seqSemi, emptyOcts())
        patternSemis = ((s.patternSemis?.count == 16 ? s.patternSemis : nil) ?? Array(repeating: nil, count: 16)).map { $0.map { fitTracks($0, emptyOcts()) } }
        if let v = s.patternVels, let n = s.patternNudges, let g = s.patternGates, let c = s.patternConds,
           v.count == 16, n.count == 16, g.count == 16, c.count == 16 {
            patternVels = v.map { $0.map { fitTracks($0, defaultVels()) } }
            patternGates = g.map { $0.map { fitTracks($0, emptyOcts()) } }; patternConds = c.map { $0.map { fitTracks($0, emptyOcts()) } }
            let fn = n.map { $0.map { fitTracks($0, emptyOcts()) } }
            patternNudges = nudgeScale == 1 ? fn : fn.map { $0?.map { $0.map { $0.map { $0 * nudgeScale } } } }
        } else {
            // Older saves shared one set of step detail across every pattern: give each stored
            // pattern that same detail so nothing changes sound; unused slots start fresh.
            for i in 0..<16 {
                let used = i == s.activePattern || s.patterns[i] != nil
                patternVels[i] = used ? seqVel : nil; patternNudges[i] = used ? seqNudge : nil
                patternGates[i] = used ? seqGate : nil; patternConds[i] = used ? seqStepCond : nil
            }
        }
        seqMutReset = fitTracks(s.seqMutReset, Array(repeating: 0, count: AppState.trackCount))
        probTime = fitTracks(s.probTime, Array(repeating: 0, count: AppState.trackCount))
        dicePeriod = s.dicePeriod ?? 0
        projectSeed = s.projectSeed ?? UInt64.random(in: UInt64.min...UInt64.max)
        euclidHits = fitTracks(s.euclidHits, Array(repeating: Array(repeating: -1, count: AppState.laneRows), count: AppState.trackCount))
        euclidRot = fitTracks(s.euclidRot, Array(repeating: Array(repeating: 0, count: AppState.laneRows), count: AppState.trackCount))
        legacyHome = [:]; resetGenerativeRun(keepLoops: false)
        loopLogFilling = Array(repeating: [], count: AppState.trackCount)
        loopLogDone = Array(repeating: [], count: AppState.trackCount)
        probTrig = fitTracks(s.probTrig, Array(repeating: 0, count: AppState.trackCount))
        probVelocity = fitTracks(s.probVelocity, Array(repeating: 0, count: AppState.trackCount))
        probOctave = fitTracks(s.probOctave, Array(repeating: 0, count: AppState.trackCount))
        probNote = fitTracks(s.probNote, Array(repeating: 0, count: AppState.trackCount))
        probRatchet = fitTracks(s.probRatchet, Array(repeating: 0, count: AppState.trackCount))
        seqCondition = fitTracks(s.seqCondition, Array(repeating: 0, count: AppState.trackCount))
        seqMutation = fitTracks(s.seqMutation, Array(repeating: 0, count: AppState.trackCount))
        drumProb = fitTracks(s.drumProb, (0..<AppState.trackCount).map { _ in (0..<AppState.laneRows).map { _ in DrumLaneProb() } })
        if s.laneRows == nil {      // saves from before 16 drum lanes: 8 rows per track
            // Those saves always reloaded on bank 1 (drumSeqBank was reset at load), so rows 0…7 stay voices 0…7.
            migrateLaneRows(shiftToUpperBank: Array(repeating: false, count: AppState.trackCount))
        }
        armedDrumLane = nil
        lockedScaleRows = s.lockedScaleRows ?? Array(repeating: nil, count: 6)
        chordTrackProgression = fitTracks(s.chordTrackProgression, Array(repeating: nil, count: AppState.trackCount))
        for t in 0..<AppState.trackCount where chordTrackProgression[t] != nil { syncChordTrackProgressionStep(track: t, step: 0) }
        // Older saves also kept a separate shared holder (what the grid showed). If the displayed
        // chord track has no progression of its own but the holder does, adopt it — that is what
        // the user was looking at.
        if let ht = holderTrack, chordTrackProgression[ht] == nil,
           let legacy = s.progressionHolder, legacy.contains(where: { $0 != nil }) {
            var holder = Array(legacy.prefix(64))
            if holder.count < 64 { holder += Array(repeating: nil, count: 64 - holder.count) }
            chordTrackProgression[ht] = holder
        }
        if let pc = s.patternChords, pc.count == 16 {
            patternChords = pc.map { $0.map { fitTracks($0, Array(repeating: nil, count: AppState.trackCount)) } }
        } else {
            // Older saves: one progression played under every pattern — keep it that way for each
            // pattern that was in use, so the song sounds the same; unused slots start empty.
            for i in 0..<16 {
                let used = i == s.activePattern || s.patterns[i] != nil
                patternChords[i] = used ? chordTrackProgression : nil
            }
        }
        chordVoiceLead = fitTracks(s.chordVoiceLead, Array(repeating: false, count: AppState.trackCount))
        chordSustain = fitTracks(s.chordSustain, Array(repeating: false, count: AppState.trackCount))
        chordStrum = fitTracks(s.chordStrum, Array(repeating: 0, count: AppState.trackCount))
        chordPadSilent = fitTracks(s.chordPadSilent, Array(repeating: false, count: AppState.trackCount))
        stripMode = fitTracks(s.stripMode, Array(repeating: 0, count: AppState.trackCount))
        seqSwing = fitTracks(s.seqSwing, Array(repeating: 0, count: AppState.trackCount))
        seqSpread = fitTracks(s.seqSpread, Array(repeating: 0, count: AppState.trackCount))
        driftEra = s.driftEra ?? 0                      // a project saved before the overhaul keeps its MUTATION
        driftTether = fitTracks(s.driftTether, Array(repeating: 3, count: AppState.trackCount))
        genLock = fitTracks(s.genLock, Array(repeating: 0, count: AppState.trackCount))
        genRoleSel = fitTracks(s.genRoleSel, Array(repeating: 0, count: AppState.trackCount))
        genComplexity = s.genComplexity ?? 50; genDensity = s.genDensity ?? 60; genSync = s.genSync ?? 40
        generateCount = s.generateCount ?? 0
        pitchLoop = fitTracks(s.pitchLoop, Array(repeating: 0, count: AppState.trackCount))
        accentLoop = fitTracks(s.accentLoop, Array(repeating: 0, count: AppState.trackCount))
        deriveLink = fitTracks(s.deriveLink, Array(repeating: nil, count: AppState.trackCount))
        // pin keys are `pattern × tracks + track`: re-key a save that used the eight-track scheme
        pins = Dictionary(uniqueKeysWithValues: (s.pins ?? [:]).compactMap { k, v in
            Int(k).map { key in (savedTracks == AppState.trackCount ? key : (key / savedTracks) * AppState.trackCount + key % savedTracks, Set(v)) } })
        chromatic = fitTracks(s.chromatic, Array(repeating: false, count: AppState.trackCount))
        strumDest = fitTracks(s.strumDest, Array(repeating: -1, count: AppState.trackCount))
        stripModValue = Array(repeating: 0, count: AppState.trackCount)
        stripRollEnd(); stripHarpRelease()
        releaseAllChordGates()
        lastVoicedFreqs = Array(repeating: [], count: AppState.trackCount)
        sampleLibrary = s.sampleLibrary ?? []
        trackSampleIds = fitTracks(s.trackSampleIds, (0..<AppState.trackCount).map { _ in Array(repeating: nil, count: 16) })
        trackZones = fitTracks(s.trackZones, (0..<AppState.trackCount).map { _ in [] })
        samplerVelFade = fitTracks(s.samplerVelFade, Array(repeating: 0, count: AppState.trackCount))
        samplerLegacy = fitTracks(s.samplerLegacy, Array(repeating: false, count: AppState.trackCount))
        // ---- v4 wavetable state ----
        trackEngine = fitTracks(s.trackEngine, Array(repeating: 0, count: AppState.trackCount))
        // ---- MIDI OUT engine settings ----
        midiOutChannel = fitTracks(s.midiOutChannel, Array(repeating: 0, count: AppState.trackCount))
        midiOutDest = fitTracks(s.midiOutDest, Array(repeating: 0, count: AppState.trackCount))
        midiOutTranspose = fitTracks(s.midiOutTranspose, Array(repeating: 0, count: AppState.trackCount))
        midiOutVel = fitTracks(s.midiOutVel, Array(repeating: 0, count: AppState.trackCount))
        midiOutProgram = fitTracks(s.midiOutProgram, Array(repeating: -1, count: AppState.trackCount))
        drumShowSamples = fitTracks(s.drumShowSamples, Array(repeating: false, count: AppState.trackCount))
        drumFxTarget = fitTracks(s.drumFxTarget, (0..<AppState.trackCount).map { _ in Array(repeating: true, count: 8) })
        oscType = fitTracks(s.oscType, (0..<AppState.trackCount).map { _ in [0, 0] })
        oscWavetable = fitTracks(s.oscWavetable, (0..<AppState.trackCount).map { _ in [1, 2] })
        oscScanPos = fitTracks(s.oscScanPos, (0..<AppState.trackCount).map { _ in [0.0, 0.0] })
        oscUnison = fitTracks(s.oscUnison, Array(repeating: 25, count: AppState.trackCount))
        // `fresh:` = what a brand-new track starts with. A save that never had track 9–16 gives them today's voices, not a legacy sound.
        filtEnvAmt = fitTracks(s.filtEnvAmt, Array(repeating: 17, count: AppState.trackCount), fresh: Array(repeating: 25, count: AppState.trackCount))
        filtEnvDec = fitTracks(s.filtEnvDec, Array(repeating: 0, count: AppState.trackCount))
        velFilt = fitTracks(s.velFilt, Array(repeating: 0, count: AppState.trackCount))
        velAmp = fitTracks(s.velAmp, Array(repeating: 100, count: AppState.trackCount))
        subVoice = fitTracks(s.subVoice, Array(repeating: 0, count: AppState.trackCount), fresh: Array(repeating: 1, count: AppState.trackCount))
        subDrive = fitTracks(s.subDrive, Array(repeating: 40, count: AppState.trackCount))
        subDetune = fitTracks(s.subDetune, Array(repeating: 45, count: AppState.trackCount))
        // nil = a save from before the FLOW voice existed: every WAVE track loads CLASSIC (invariant 7)
        wtVoice = fitTracks(s.wtVoice, Array(repeating: 0, count: AppState.trackCount), fresh: Array(repeating: 1, count: AppState.trackCount))
        wvScanEnv = fitTracks(s.wvScanEnv, Array(repeating: 50, count: AppState.trackCount))
        wvVelScan = fitTracks(s.wvVelScan, Array(repeating: 40, count: AppState.trackCount))
        wvCharacter = fitTracks(s.wvCharacter, Array(repeating: 0, count: AppState.trackCount))
        // nil = a save from before the QUANTA voice existed: every GRAN track loads CLASSIC (invariant 7)
        granVoice = fitTracks(s.granVoice, Array(repeating: 0, count: AppState.trackCount), fresh: Array(repeating: 1, count: AppState.trackCount))
        qDens = fitTracks(s.qDens, Array(repeating: 96, count: AppState.trackCount)); qGrain = fitTracks(s.qGrain, Array(repeating: 30, count: AppState.trackCount))
        qSpray = fitTracks(s.qSpray, Array(repeating: 0, count: AppState.trackCount)); qTime = fitTracks(s.qTime, Array(repeating: 75, count: AppState.trackCount))
        qShift = fitTracks(s.qShift, Array(repeating: 50, count: AppState.trackCount)); qChaos = fitTracks(s.qChaos, Array(repeating: 0, count: AppState.trackCount))
        qTone = fitTracks(s.qTone, Array(repeating: 0, count: AppState.trackCount)); qVelPos = fitTracks(s.qVelPos, Array(repeating: 50, count: AppState.trackCount))
        qTouch = fitTracks(s.qTouch, Array(repeating: 40, count: AppState.trackCount))
        granSourceKey = Array(repeating: "", count: AppState.trackCount)
        arpMode = fitTracks(s.arpMode, Array(repeating: 0, count: AppState.trackCount))
        arpRate = fitTracks(s.arpRate, Array(repeating: 3, count: AppState.trackCount))
        arpRange = fitTracks(s.arpRange, Array(repeating: 1, count: AppState.trackCount))
        arpGate = fitTracks(s.arpGate, Array(repeating: 55, count: AppState.trackCount))
        arpPulse = fitTracks(s.arpPulse, Array(repeating: 100, count: AppState.trackCount))
        arpChance = fitTracks(s.arpChance, Array(repeating: 100, count: AppState.trackCount))
        arpAccent = fitTracks(s.arpAccent, Array(repeating: 0, count: AppState.trackCount))
        arpSpice = fitTracks(s.arpSpice, Array(repeating: 0, count: AppState.trackCount))
        for t in 0..<AppState.trackCount { arpClear(t) }
        oscWtMotion = fitTracks(s.oscWtMotion, Array(repeating: 50, count: AppState.trackCount))
        oscWtMotionRate = fitTracks(s.oscWtMotionRate, Array(repeating: 35, count: AppState.trackCount))
        // Re-embed any project tables that aren't already in the library, then rebuild the audio cache.
        if let tables = s.embeddedTables {
            for wt in tables where !wavetableLibrary.contains(where: { $0.id == wt.id }) {
                wavetableLibrary.append(wt)
            }
        }
        rebuildWavetableCache()
        oscMorph = fitTracks(s.oscMorph, Array(repeating: 0.5, count: AppState.trackCount))
        suggestionRow = []; suggestionZone = -1; selectedDiscoveryChord = nil
        chordHistory = []; chordSources = [:]; refreshActiveChord(); resetFollowMemory()
        // v5: restore the song chain; undo does not survive a project reload (new session).
        songChain = s.songChain ?? []
        currentChainIndex = 0; chainPlayingIndex = -1; chainCursor = 0; isQueueRecording = false
        clearUndoHistory()
        // ---- v6 granular params (buffers are restored via the sampleLibrary above) ----
        granGrainSize = fitTracks(s.granGrainSize, Array(repeating: 23, count: AppState.trackCount))
        granDensity   = fitTracks(s.granDensity, Array(repeating: 31, count: AppState.trackCount))
        // v11: heads/offset were retired (they had no effect); width/jitter inherit their slots
        granWidth     = fitTracks(s.granWidth ?? s.granHeads, Array(repeating: 0, count: AppState.trackCount))
        granJitter    = fitTracks(s.granJitter ?? s.granOffset, Array(repeating: 0, count: AppState.trackCount))
        granRate      = fitTracks(s.granRate, Array(repeating: 50, count: AppState.trackCount))
        granWindow    = fitTracks(s.granWindow, Array(repeating: 50, count: AppState.trackCount))
        granFilter    = fitTracks(s.granFilter, Array(repeating: 0, count: AppState.trackCount))
        granScatter   = fitTracks(s.granScatter, Array(repeating: 0, count: AppState.trackCount))
        granFeedback  = fitTracks(s.granFeedback, Array(repeating: 0, count: AppState.trackCount))
        granPitchRand = fitTracks(s.granPitchRand, Array(repeating: 0, count: AppState.trackCount))
        granMode      = fitTracks(s.granMode, Array(repeating: 0, count: AppState.trackCount))
        granSource    = fitTracks(s.granSource, Array(repeating: 0, count: AppState.trackCount))
        granFrozen    = fitTracks(s.granFrozen, Array(repeating: false, count: AppState.trackCount))
        granReverse   = fitTracks(s.granReverse, Array(repeating: false, count: AppState.trackCount))
        granScrub     = Array(repeating: 0.0, count: AppState.trackCount)
        granSpray     = fitTracks(s.granSpray, Array(repeating: 0, count: AppState.trackCount))
        granAttack    = fitTracks(s.granAttack, Array(repeating: 6, count: AppState.trackCount))
        granRelease   = fitTracks(s.granRelease, Array(repeating: 30, count: AppState.trackCount))
        granMix       = fitTracks(s.granMix, Array(repeating: 100, count: AppState.trackCount))
        texturePreset = fitTracks(s.texturePreset, Array(repeating: -1, count: AppState.trackCount))
        texAutoTarget = fitTracks(s.texAutoTarget, Array(repeating: 0, count: AppState.trackCount))
        texAutoSteps  = fitTracks(s.texAutoSteps, Array(repeating: Array(repeating: -1, count: 64), count: AppState.trackCount))
        texturePlaying = Array(repeating: false, count: AppState.trackCount)   // never auto-start a texture on load
        // Texture migration: granular used to be engine #3 inside a melodic track. Legacy saves
        // (pre-granSynthEra) migrate those tracks to the texture type; new saves keep melodic
        // GRAN tracks as the playable granular synth. Texture tracks always pin engine 3.
        let legacySave = !(s.granSynthEra ?? false)
        for t in 0..<AppState.trackCount {
            if legacySave && trackEngine[t] == 3 { trackTypes[t] = "texture" }
            if trackTypes[t] == "texture" { trackEngine[t] = 3 }
        }
        workspaceMode = s.workspaceMode ?? .split
        // a save without fmParams predates PRISM (every track CLASSIC); tracks the save never had are new and start PRISM
        fmParams = fitTracks(s.fmParams, (0..<AppState.trackCount).map { _ in var p = FMTrackParams(); p.voice = nil; return p },
                             fresh: (0..<AppState.trackCount).map { _ in FMTrackParams() })
        migrateFMParams(&fmParams)
        droneParams = fitTracks(s.droneParams, Array(repeating: DroneTrackParams(), count: AppState.trackCount))
        pushGains(); pushPan(); pushFX(); pushMorph()
        pushAllGranularBuffers(); pushGranular(); pushFM(); pushDrone(); pushDroneChords(force: true)
        for t in 0..<AppState.trackCount {
            reloadSampleForTrack(track: t)
        }
        return true
    }
}

#if canImport(SwiftUI) && !POLYHARMONICON_DESKTOP
// ---- palette ----
extension Color {
    init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: h).scanHexInt64(&v)
        self = Color(red: Double((v >> 16) & 0xFF) / 255,
                     green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }
}

// ============================================================
//  Polyharmonicon warm laboratory-instrument theme
//  Ivory enamel chassis, cream control surfaces, dark printed ink,
//  and a restrained family of pastel hardware accents.
// ============================================================
enum PH {
    static let petrol = Color(hex: "#28656A")
    static let chartreuse = Color(hex: "#9BA35F")
    static let pink = Color(hex: "#C78080")
    static let screenInk = Color(hex: "#EBECDD")
    static let screenDim = Color(hex: "#B8C6BE")
    static let screenLine = Color(hex: "#839A90")
    static let screenPanel = Color(hex: "#183B3C")
    // Warm ivory enamel, with a restrained walnut reveal
    static let shell      = Color(hex: "#194D52")
    static let void       = Color(hex: "#153C40")
    static let chassisTop = Color(hex: "#E1D2B7")
    static let chassisMid = Color(hex: "#D9C7A9")
    static let chassisLow = Color(hex: "#123B3E")

    // Recessed grid beds, ivory caps, and a distinct warm-white information screen.
    static let well       = Color(hex: "#CAC3B1")
    static let wellHi     = Color(hex: "#AAA18D")
    static let screen     = Color(hex: "#0D2C2E")
    static let cell       = Color(hex: "#E2D6BD")
    static let surface    = Color(hex: "#E2D6BD")
    static let surfaceHi  = Color(hex: "#F4EDD9")

    static let border     = Color(hex: "#393832")
    static let bezelHi    = border.opacity(0.34)
    static let bezelLo    = border.opacity(0.12)

    // Screws
    static let screwHi    = surfaceHi
    static let screwMid   = border
    static let screwLow   = border

    // Text & accents
    static let ink        = Color(hex: "#242622")
    static let label      = Color(hex: "#3E4139")
    static let labelDim   = Color(hex: "#484A41")
    // Silkscreen annotation inks — the printed-legend layer (matches the footer captions).
    static let silk       = border.opacity(0.74)
    static let silkDim    = border.opacity(0.28)
    static let accent     = Color(hex: "#C78080")
    static let warning    = Color(hex: "#C78080")
    static let greyArc    = border.opacity(0.16)
    static let line       = border.opacity(0.30)
    static let lineSoft   = border.opacity(0.10)
    static let ledDim     = border.opacity(0.18)
}
#endif

// Dusty vintage accents. These arrays are the single source of truth for track identity,
// pads, ribbons, chord rows and texture presets — so all 8 must stay visually distinct
// (pads carry no text; colour IS the label). Ordered as a warm→cool→warm wheel built from
// the panel's rose / chartreuse / petrol family.
// Tracks 9–16 (page 2) reuse the eight accents in the same order: a page is always eight distinct colours.
let trackHex = trackHexBase + trackHexBase
let trackHexBase = ["#C78080",   // 1 dusty rose
                "#C9965A",   // 2 ochre
                "#9BA35F",   // 3 chartreuse
                "#6F9A74",   // 4 sage
                "#3C858A",   // 5 petrol teal
                "#5A7A9E",   // 6 slate blue
                "#8F6F95",   // 7 mauve
                "#A45A52"]   // 8 brick

let encoderHex = ["#28656A", "#9BA35F", "#9BA35F", "#28656A",
                  "#C78080", "#9BA35F", "#C78080", "#28656A"]

let modeColorHex: [Mode: String] = [
    .none: "#3C858A", .ENGINE: "#C78080", .PTRN: "#9BA35F", .MIX: "#9BA35F",
    .SOUND: "#C78080", .FX: "#C78080", .SCALE: "#3C858A"
]
let shiftColorHex = "#9BA35F"

// One gradient stop per letter of "Polyharmonicon" (14) — see LogoView.
let logoColors = ["#C78080", "#9BA35F", "#9BA35F", "#9BA35F", "#9BA35F", "#9BA35F", "#9BA35F",
                  "#28656A", "#28656A", "#28656A", "#28656A", "#C78080", "#C78080", "#C78080"]

let stripHex = trackHex

let drumNames = ["KICK 1", "SNARE 1", "C-HAT 1", "O-HAT 1", "O-HAT 2", "TOM 1", "TOM 2", "ZAP",
                 "KICK 2", "CLAP", "COWBELL", "SHAKER", "RIM", "CYMBAL", "LASER 1", "LASER 2"]
let drumHex = trackHex

let chordModifiers = ["7th", "maj7", "sus4", "add9"]
let chordModifiersFull = ["7th", "maj7", "sus4", "add9", "Inv 1", "Strum", "Bass"]
let romanMajor = ["I", "ii", "iii", "IV", "V", "vi", "vii°"]
let romanMinor = ["i", "ii°", "III", "iv", "v", "VI", "VII"]
let minorLikeScales: Set<String> = ["Minor", "Dorian", "Phrygian"]
let chordRowHex = trackHex   // indexed by row 0..7

/// One drum lane's 7 generative probabilities (octave/note are inert for un-pitched drums
/// but kept so the encoder model is identical to melodic tracks — see §3.10 unifying rule).
struct DrumLaneProb: Codable {
    var trig = 0; var velocity = 0; var octave = 0; var note = 0
    var ratchet = 0; var condition = 0; var mutation = 0
}

/// The per-fire probability set, resolved from either per-track macros or a drum lane.
struct StepProb {
    var trig = 0, velocity = 0, octave = 0, note = 0, ratchet = 0, condition = 0
}

struct ScopeSnapshot { var osc1: OscParams; var osc2: OscParams; var id: Int }
struct ChordMemory { var scale: String; var root: Int; var degree: Int }

// ---- Chord Mode v2 models ----
struct LockedScale: Codable { var root: Int; var scale: String }
struct ChordRef: Codable {
    var root: Int; var scale: String; var degree: Int
    var variation: String? = nil
    var label: String = ""
    var hold: Int = 0            // gate length in steps; 0 = STAB (track GATE toggle decides sustain)
}
// The 8 confirmed variation modifiers (col-7 column shows the first 6; Ext/Bass live in the toolbar).
let chordVariations = ["maj7", "7th", "sus4", "add9", "Inv1", "Inv2", "Ext", "Bass"]
struct SuggestedChord { var scale: String; var degree: Int; var label: String; var root: Int? = nil }

/// One resolved generative fire (post-probability), logged so CAPTURE can commit what was heard.
struct LoopHit: Codable {
    var row: Int; var step: Int; var vel: Double; var oct: Int
    var gate = 0, semi = 0, nudge = 0, cond = 0        // everything a KEEP needs to commit what was heard, not only which cells
}

/// Tiny deterministic RNG for DICE mode — the same seed always replays the same variation.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

// ============================================================
//  Sound preset (v13) — one track's SOUND, portable across projects.
//  Everything optional so presets stay decodable as engines evolve
//  (same discipline as ProjectSnapshot). Samples embed as [Sample]
//  (their audio lives as WAV files in Documents, so this is a path
//  reference, not a payload); drawn wavetables embed whole.
// ============================================================
struct SoundPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var created: Double = Date().timeIntervalSince1970
    var type: String                       // melodic / chord / drum / texture
    var engine: Int                        // 0 SUB · 1 WAVE · 2 SMPL · 3 GRAN · 4 LFM
    // subtractive / shared osc chain (also carries the ADSR + filter for SMPL)
    var synth: TrackSynth? = nil
    // FM
    var fm: FMTrackParams? = nil
    // wavetable
    var oscType: [Int]? = nil
    var oscWavetable: [Int]? = nil
    var oscScanPos: [Double]? = nil
    var oscMorph: Double? = nil
    var oscUnison: Double? = nil
    var oscWtMotion: Double? = nil
    var oscWtMotionRate: Double? = nil
    var embeddedTables: [Wavetable]? = nil
    // FILT page (engines 0/1): filter-env depth/time + velocity routing
    var filtEnvAmt: Double? = nil
    var filtEnvDec: Double? = nil
    var velFilt: Double? = nil
    var velAmp: Double? = nil
    // SUB voice (nil = saved before the ANALOG voice → CLASSIC)
    var subVoice: Int? = nil
    var subDrive: Double? = nil
    var subDetune: Double? = nil
    // WAVE voice (nil = saved before the FLOW voice → CLASSIC)
    var wtVoice: Int? = nil
    var wvScanEnv: Double? = nil
    var wvVelScan: Double? = nil
    var wvCharacter: Double? = nil
    // GRAN voice (nil = saved before the QUANTA voice → CLASSIC)
    var granVoice: Int? = nil
    var qDens: Double? = nil, qGrain: Double? = nil, qSpray: Double? = nil, qTime: Double? = nil, qShift: Double? = nil
    var qChaos: Double? = nil, qTone: Double? = nil, qVelPos: Double? = nil, qTouch: Double? = nil
    // ARP page
    var arpMode: Int? = nil
    var arpRate: Int? = nil
    var arpRange: Int? = nil
    var arpGate: Double? = nil
    var arpPulse: Double? = nil
    var arpChance: Double? = nil
    var arpAccent: Double? = nil
    var arpSpice: Double? = nil
    // granular / texture
    var granGrainSize: Double? = nil
    var granDensity: Double? = nil
    var granJitter: Double? = nil
    var granWidth: Double? = nil
    var granFeedback: Double? = nil
    var granPitchRand: Double? = nil
    var granSpray: Double? = nil
    var granRate: Double? = nil
    var granWindow: Double? = nil
    var granFilter: Double? = nil
    var granAttack: Double? = nil
    var granRelease: Double? = nil
    var granMix: Double? = nil
    var granScatter: Int? = nil
    var granMode: Int? = nil
    var granReverse: Bool? = nil
    var texAutoTarget: Int? = nil
    // drums
    var drumParams: [DrumRawParams]? = nil
    // sample references (sampler engine / kits / texture source)
    var samples: [Sample]? = nil
    var sampleSlots: [UUID?]? = nil
    var sampleZones: [SampleZone]? = nil
    // modulation + insert FX (part of the sound's character)
    var synthLFOs: [LFOConfig]? = nil
    var fxChain: [FXSlotConfig]? = nil
    var fxLFOs: [LFOConfig]? = nil
}

/// The track count of every project saved before the sixteen-track build.
let phLegacyTrackCount = 8

/// A per-track array read from a project: a save with fewer tracks (eight) keeps its saved entries untouched, and the tracks
/// it never had take the defaults of a brand-new track. `legacy` is the full-width default for a field the save predates
/// (an old sound era); `fresh` is what a brand-new track starts with when that differs. Extra entries are dropped.
func fitTracks<T>(_ saved: [T]?, _ legacy: @autoclosure () -> [T], fresh: @autoclosure () -> [T]? = nil) -> [T] {
    let n = AppState.trackCount
    guard let s = saved else {
        let l = legacy()
        guard let f = fresh(), l.count == n, f.count == n else { return l }
        return Array(l.prefix(phLegacyTrackCount)) + Array(f[phLegacyTrackCount...])
    }
    if s.count == n { return s }
    if s.count > n { return Array(s.prefix(n)) }
    let tail = fresh() ?? legacy()
    return s + Array(tail[s.count...])
}

struct ProjectSnapshot: Codable {
    var trackCount: Int? = nil               // nil = an eight-track save (before the sixteen-track build)
    var seqs: [[[Bool]]]
    var patterns: [[[[Bool]]]?]
    var patternOcts: [[[[Int]]]?]? = nil
    var activePattern: Int
    var seqLength: [Int]
    var seqPlayDir: [Int]
    var seqProb: [Int]
    var padOctave: [Int]
    var vol: [Double]
    var pan: [Double]? = nil
    var muted: [Bool]
    var soloed: [Bool]
    var follow: [Bool]
    var bpm: Int
    var root: Int
    var scale: String
    var trackTypes: [String]
    var strumMode: [Bool]
    var tracks: [TrackSynth]
    var drumParams: [[DrumRawParams]]
    var fxChains: [[FXSlotConfig]]
    var fxLFOs: [[LFOConfig]]
    var synthLFOs: [[LFOConfig]]
    var metronome: Bool? = nil
    var countIn: Bool? = nil
    // ---- generative sequencer (Phase 3) — all optional for backward-compat ----
    var seqVel: [[[Double]]]? = nil
    var seqOct: [[[Int]]]? = nil
    var seqNudge: [[[Int]]]? = nil
    var laneRows: Int? = nil                 // nil = legacy 8-row sequencer arrays (drum bank chosen by drumSeqBank)
    var nudgeUnit: Int? = nil                // nil = legacy percent; else units per percent
    var seqGate: [[[Int]]]? = nil            // per-step gate length (steps); 0 = AUTO one-shot
    // ---- generative v2 ----
    var seqStepCond: [[[Int]]]? = nil
    var seqMutReset: [Int]? = nil
    var probTime: [Int]? = nil
    var dicePeriod: Int? = nil
    var projectSeed: UInt64? = nil
    var euclidHits: [[Int]]? = nil
    var euclidRot: [[Int]]? = nil
    var probTrig: [Int]? = nil
    var probVelocity: [Int]? = nil
    var probOctave: [Int]? = nil
    var probNote: [Int]? = nil
    var probRatchet: [Int]? = nil
    var seqCondition: [Int]? = nil
    var seqMutation: [Int]? = nil
    var drumProb: [[DrumLaneProb]]? = nil
    var seqPolyMode: [Bool]? = nil
    var stepRecordActive: [Bool]? = nil
    // ---- Chord Mode v2 (Phase 4) ----
    var lockedScaleRows: [LockedScale?]? = nil
    var progressionHolder: [ChordRef?]? = nil
    var chordTrackProgression: [[ChordRef?]?]? = nil
    // ---- touch strip mode ----
    var stripMode: [Int]? = nil
    // ---- chord playback character (voice-leading / sustain / strum) ----
    var chordVoiceLead: [Bool]? = nil
    var chordSustain: [Bool]? = nil
    var chordStrum: [Int]? = nil
    var chordPadSilent: [Bool]? = nil
    // ---- Sampler v3 (B3: samples embedded in the project) ----
    var sampleLibrary: [Sample]? = nil
    var trackSampleIds: [[UUID?]]? = nil
    var trackZones: [[SampleZone]]? = nil       // MULTI-SAMPLE (nil = a pre-zones project: every sampler track is one sample, whole keyboard)
    var samplerVelFade: [Int]? = nil
    var samplerLegacy: [Bool]? = nil
    // ---- Wavetable v4 (engine state + self-contained embedded tables) ----
    var trackEngine: [Int]? = nil
    var oscType: [[Int]]? = nil
    var oscWavetable: [[Int]]? = nil
    var oscScanPos: [[Double]]? = nil
    var embeddedTables: [Wavetable]? = nil    // the drawn tables this project uses (self-contained)
    // ---- v12 wavetable sound-design (unison spread + per-note scan motion) ----
    var oscUnison: [Double]? = nil
    var oscWtMotion: [Double]? = nil
    var oscWtMotionRate: [Double]? = nil
    // FILT page (engines 0/1): filter-env depth/time + velocity routing
    var filtEnvAmt: [Double]? = nil
    var filtEnvDec: [Double]? = nil
    var velFilt: [Double]? = nil
    var velAmp: [Double]? = nil
    // SUB voice per track. nil = a save from before the ANALOG voice existed: every track loads CLASSIC,
    // so old projects sound exactly as they were made (CLAUDE.md invariant 7).
    var subVoice: [Int]? = nil
    var subDrive: [Double]? = nil
    var subDetune: [Double]? = nil
    // WAVE voice per track. nil = a save from before the FLOW voice existed: every track loads CLASSIC.
    var wtVoice: [Int]? = nil
    var wvScanEnv: [Double]? = nil
    var wvVelScan: [Double]? = nil
    var wvCharacter: [Double]? = nil
    // GRAN voice per track. nil = a save from before the QUANTA voice existed: every track loads CLASSIC.
    var granVoice: [Int]? = nil
    var qDens: [Double]? = nil, qGrain: [Double]? = nil, qSpray: [Double]? = nil, qTime: [Double]? = nil, qShift: [Double]? = nil
    var qChaos: [Double]? = nil, qTone: [Double]? = nil, qVelPos: [Double]? = nil, qTouch: [Double]? = nil
    // ARP page (melodic / chord / MIDI OUT tracks)
    var arpMode: [Int]? = nil
    var arpRate: [Int]? = nil
    var arpRange: [Int]? = nil
    var arpGate: [Double]? = nil
    var arpPulse: [Double]? = nil
    var arpChance: [Double]? = nil
    var arpAccent: [Double]? = nil
    var arpSpice: [Double]? = nil
    // ---- v5 Song Mode ----
    var songChain: [Int]? = nil
    // ---- v6 Granular (source buffers ride the sampleLibrary; only the scalar params live here) ----
    var granGrainSize: [Double]? = nil
    var granDensity: [Double]? = nil
    var granHeads: [Double]? = nil
    var granOffset: [Double]? = nil
    var granFeedback: [Double]? = nil
    var granPitchRand: [Double]? = nil
    var granMode: [Int]? = nil
    var granReverse: [Bool]? = nil
    // Saves that know the melodic GRAN synth set this; absent = legacy save whose engine-3
    // tracks were textures and must migrate to the texture type on load.
    var granSynthEra: Bool? = nil
    var granSource: [Int]? = nil      // LIVE granular routing (0 = sample, 1…8 = tap that track)
    var granFrozen: [Bool]? = nil
    var strumDest: [Int]? = nil          // chord strip → melodic track (-1 = SELF); nil = pre-feature save
    // Saved from 2026-09 on (nil in older files → the values those builds always reloaded with).
    var seqSwing: [Int]? = nil
    var seqSpread: [Int]? = nil
    var chromatic: [Bool]? = nil
    var oscMorph: [Double]? = nil
    var patternVels: [[[[Double]]]?]? = nil
    var patternNudges: [[[[Int]]]?]? = nil
    var patternGates: [[[[Int]]]?]? = nil
    var patternConds: [[[[Int]]]?]? = nil
    var patternChords: [[[ChordRef?]?]?]? = nil
    var seqSemi: [[[Int]]]? = nil
    var patternSemis: [[[[Int]]]?]? = nil
    // Generative overhaul (2026-10): absent in older files → driftEra 0 (the old per-loop MUTATION keeps sounding as it did) and everything else off.
    var driftEra: Int? = nil
    var driftTether: [Int]? = nil
    var genLock: [Int]? = nil
    var genRoleSel: [Int]? = nil
    var genComplexity: Int? = nil
    var genDensity: Int? = nil
    var genSync: Int? = nil
    var generateCount: Int? = nil
    var pitchLoop: [Int]? = nil
    var accentLoop: [Int]? = nil
    var deriveLink: [DeriveLink?]? = nil
    var pins: [String: [Int]]? = nil
    // ---- Texture track (full-quality granular extras + preset selection) ----
    var granSpray: [Double]? = nil
    var granAttack: [Double]? = nil
    var granRelease: [Double]? = nil
    var granMix: [Double]? = nil
    // ---- v11 granular sound-design params (heads/offset above are legacy decode-only) ----
    var granJitter: [Double]? = nil
    var granWidth: [Double]? = nil
    var granRate: [Double]? = nil
    var granWindow: [Double]? = nil
    var granFilter: [Double]? = nil
    var granScatter: [Int]? = nil
    var texturePreset: [Int]? = nil
    var texAutoTarget: [Int]? = nil
    var texAutoSteps: [[Int]]? = nil
    var fmParams: [FMTrackParams]? = nil
    var droneParams: [DroneTrackParams]? = nil      // nil = a save from before DRONE (no track can be on it)
    var drumShowSamples: [Bool]? = nil
    var drumFxTarget: [[Bool]]? = nil
    var followMode: [Int]? = nil
    var workspaceMode: WorkspaceMode? = nil
    var drumSeqBank: [Int]? = nil
    // ---- MIDI OUT engine (trackEngine == 5) ----
    var midiOutChannel: [Int]? = nil
    var midiOutDest: [Int]? = nil
    var midiOutTranspose: [Int]? = nil
    var midiOutVel: [Int]? = nil
    var midiOutProgram: [Int]? = nil
}

// ======================================================
//  MIDI input engine (CoreMIDI)
// ======================================================
/// Auto-connecting MIDI input: subscribes to every source (USB, network, virtual — new devices
/// attach automatically via the setup-changed notification) and forwards channel-voice notes plus
/// system-real-time clock/transport to AppState callbacks on the main queue. Receive-only for
/// now; the hardware philosophy keeps configuration to two menu toggles (INPUT / SYNC).
/// External MIDI clock → a predicted sample grid. Pulses (24 per quarter) arrive with their
/// CoreMIDI timestamps already mapped to samples; a least-squares line through the last two beats
/// gives the exact tempo (not rounded to whole BPM) and where any future pulse lands, so steps are
/// scheduled ahead on the external grid instead of chasing it. A gap (clock stopped) restarts the fit.
struct MIDIClockFollower {
    static let window = 48                      // pulses in the fit (two beats)
    private(set) var lastIndex = -1             // index of the most recent pulse
    private var pts: [(i: Double, s: Double)] = []
    private var slope: Double? = nil            // samples per pulse
    private var intercept = 0.0
    let gapSamples: Double

    init(sampleRate: Double = 48_000) { gapSamples = sampleRate * 0.5 }

    mutating func pulse(atSample s: Double) {
        if let last = pts.last, s - last.s > gapSamples { pts.removeAll(); slope = nil }
        lastIndex += 1
        pts.append((Double(lastIndex), s))
        if pts.count > Self.window { pts.removeFirst(pts.count - Self.window) }
        fit()
    }
    mutating func reset() { pts.removeAll(); slope = nil; lastIndex = -1 }

    var samplesPerPulse: Double? { slope }
    var hasTempo: Bool { slope != nil }
    /// Predicted sample time of pulse `k` (nil until at least 3 pulses define a tempo).
    func predict(pulse k: Int) -> Double? {
        guard let b = slope else { return nil }
        return intercept + b * Double(k)
    }
    func bpm(sampleRate sr: Double) -> Double? {
        guard let b = slope, b > 0 else { return nil }
        return 60 * sr / (24 * b)
    }

    private mutating func fit() {
        let n = Double(pts.count)
        guard n >= 3 else { slope = nil; return }
        var si = 0.0, ss = 0.0, sii = 0.0, sis = 0.0
        for p in pts { si += p.i; ss += p.s; sii += p.i * p.i; sis += p.i * p.s }
        let den = n * sii - si * si
        guard den != 0 else { return }
        let b = (n * sis - si * ss) / den
        guard b.isFinite, b > 0 else { return }
        slope = b
        intercept = (ss - b * si) / n
    }
}

#if canImport(CoreMIDI) && !POLYHARMONICON_DESKTOP
final class MIDIEngine {
    static let shared = MIDIEngine()

    enum Transport { case start, stop, cont }

    var onNoteOn: ((Int, Double) -> Void)?      // (note, velocity 0…1)
    var onNoteOff: ((Int) -> Void)?
    var onClockPulse: ((UInt64) -> Void)?       // one 24-ppqn clock pulse at its CoreMIDI host time
    var onTransport: ((Transport) -> Void)?
    var onSetupChanged: (() -> Void)?           // a device came or went (main thread)
    private(set) var sourceCount = 0

    private var client = MIDIClientRef()
    private var inPort = MIDIPortRef()
    private var outPort = MIDIPortRef()
    private var virtualSource = MIDIEndpointRef()
    private static let virtualSourceName = "Polyharmonicon Out"

    func start() {
        guard client == 0 else { return }
        let status = MIDIClientCreateWithBlock("Polyharmonicon" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.connectSources(); self?.onSetupChanged?() }
            }
        }
        guard status == noErr else { return }
        MIDIInputPortCreateWithProtocol(client, "PolyharmoniconIn" as CFString, ._1_0, &inPort) {
            [weak self] evtList, _ in
            self?.handle(evtList)
        }
        MIDIOutputPortCreate(client, "PolyharmoniconOut" as CFString, &outPort)
        // Virtual source: other iPad apps can subscribe to "Polyharmonicon Out" even with no
        // hardware interface attached — the MIDI OUT engine always has somewhere to speak.
        MIDISourceCreateWithProtocol(client, MIDIEngine.virtualSourceName as CFString, ._1_0, &virtualSource)
        connectSources()
    }

    private func connectSources() {
        let n = MIDIGetNumberOfSources()
        var connected = 0
        for i in 0..<n {
            let src = MIDIGetSource(i)
            // Never subscribe to our own virtual output — that would loop MIDI OUT back into MIDI IN.
            if endpointName(src) == MIDIEngine.virtualSourceName { continue }
            MIDIPortConnectSource(inPort, src, nil)
            connected += 1
        }
        sourceCount = connected
    }

    // ---- MIDI OUT (trackEngine == 5 sequences an external instrument) ----
    private func endpointName(_ ref: MIDIEndpointRef) -> String {
        var cf: Unmanaged<CFString>?
        MIDIObjectGetStringProperty(ref, kMIDIPropertyDisplayName, &cf)
        return (cf?.takeRetainedValue() as String?) ?? "MIDI \(ref)"
    }

    var destinationCount: Int { MIDIGetNumberOfDestinations() }
    func destinationName(_ i: Int) -> String {
        guard i >= 0, i < MIDIGetNumberOfDestinations() else { return "—" }
        return endpointName(MIDIGetDestination(i)).uppercased()
    }

    /// One MIDI-1.0 channel-voice word, out the virtual source plus the chosen destination
    /// (`dest` 0 = every attached destination, else `dest - 1` from the current device list).
    /// `hostTime` (mach ticks, 0 = now) lets CoreMIDI deliver on the sequencer's sample grid.
    private func send(status: UInt8, d1: Int, d2: Int, dest: Int, hostTime: UInt64 = 0) {
        guard client != 0 else { return }
        let word: UInt32 = (0x2 << 28) | (UInt32(status) << 16)
                         | (UInt32(d1 & 0x7F) << 8) | UInt32(d2 & 0x7F)
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        withUnsafePointer(to: word) { w in
            _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, hostTime, 1, w)
        }
        if virtualSource != 0 { MIDIReceivedEventList(virtualSource, &list) }
        guard outPort != 0 else { return }
        let n = MIDIGetNumberOfDestinations()
        if dest <= 0 {
            for i in 0..<n { MIDISendEventList(outPort, MIDIGetDestination(i), &list) }
        } else if dest - 1 < n {
            MIDISendEventList(outPort, MIDIGetDestination(dest - 1), &list)
        }
    }

    func noteOn(note: Int, velocity: Int, channel: Int, dest: Int, hostTime: UInt64 = 0) {
        send(status: 0x90 | UInt8(channel & 0x0F), d1: note, d2: max(1, velocity), dest: dest, hostTime: hostTime)
    }
    func noteOff(note: Int, channel: Int, dest: Int, hostTime: UInt64 = 0) {
        send(status: 0x80 | UInt8(channel & 0x0F), d1: note, d2: 0, dest: dest, hostTime: hostTime)
    }
    func programChange(_ program: Int, channel: Int, dest: Int) {
        send(status: 0xC0 | UInt8(channel & 0x0F), d1: program, d2: 0, dest: dest)
    }
    /// CC 120 (all sound off) + CC 123 (all notes off) — the external panic pair.
    func allNotesOff(channel: Int, dest: Int) {
        send(status: 0xB0 | UInt8(channel & 0x0F), d1: 120, d2: 0, dest: dest)
        send(status: 0xB0 | UInt8(channel & 0x0F), d1: 123, d2: 0, dest: dest)
    }

    // ---- system real-time out (MIDI clock / transport) ----
    // Clock is device-level (no channel, no destination picker): every attached destination and
    // the virtual source get the same 24-PPQN grid, host-time-stamped off the sample clock.
    func clockPulse(hostTime: UInt64) { sendRealtime(0xF8, hostTime: hostTime) }
    func transportStart(hostTime: UInt64 = 0) { sendRealtime(0xFA, hostTime: hostTime) }
    func transportStop() { sendRealtime(0xFC, hostTime: 0) }
    private func sendRealtime(_ status: UInt8, hostTime: UInt64) {
        guard client != 0 else { return }
        let word: UInt32 = (0x1 << 28) | (UInt32(status) << 16)   // UMP system real-time
        var list = MIDIEventList()
        let packet = MIDIEventListInit(&list, ._1_0)
        withUnsafePointer(to: word) { w in
            _ = MIDIEventListAdd(&list, MemoryLayout<MIDIEventList>.size, packet, hostTime, 1, w)
        }
        if virtualSource != 0 { MIDIReceivedEventList(virtualSource, &list) }
        guard outPort != 0 else { return }
        for i in 0..<MIDIGetNumberOfDestinations() {
            MIDISendEventList(outPort, MIDIGetDestination(i), &list)
        }
    }

    /// Walk the MIDI-1.0-protocol UMP words (32 bits each) of every packet in the list.
    func handle(_ evtList: UnsafePointer<MIDIEventList>) {      // internal: exercised by tests
        // Walk the packets IN the list. (Stepping MIDIEventPacketNext from a local copy of the first
        // packet — as this used to — reads past that copy into unrelated memory for packet 2+,
        // i.e. whenever a controller/DAW batches events: chords, notes + clock.)
        guard let packetOffset = MemoryLayout<MIDIEventList>.offset(of: \MIDIEventList.packet),
              let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) else { return }
        var packetPtr = UnsafeRawPointer(evtList).advanced(by: packetOffset)
            .assumingMemoryBound(to: MIDIEventPacket.self)
        for _ in 0..<evtList.pointee.numPackets {
            let wordCount = min(64, Int(packetPtr.pointee.wordCount))
            do {
                let words = UnsafeBufferPointer(
                    start: UnsafeRawPointer(packetPtr).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self),
                    count: wordCount)
                var i = 0
                while i < wordCount {
                    let w = words[i]
                    switch w >> 28 {                       // UMP message type
                    case 0x1:                              // system real-time / common (1 word)
                        let ts = packetPtr.pointee.timeStamp
                        handleRealtime(UInt8((w >> 16) & 0xFF), hostTime: ts != 0 ? ts : mach_absolute_time())
                        i += 1
                    case 0x2:                              // MIDI 1.0 channel voice (1 word)
                        handleVoice(status: UInt8((w >> 16) & 0xFF),
                                    d1: Int((w >> 8) & 0x7F), d2: Int(w & 0x7F))
                        i += 1
                    case 0x0: i += 1                       // utility
                    case 0x3, 0x4: i += 2                  // sysex7 / MIDI 2.0 voice
                    case 0x5: i += 4                       // sysex8
                    default: i += 1
                    }
                }
            }
            packetPtr = UnsafePointer(MIDIEventPacketNext(packetPtr))
        }
    }

    private func handleVoice(status: UInt8, d1: Int, d2: Int) {
        switch status & 0xF0 {
        case 0x90 where d2 > 0:
            DispatchQueue.main.async { self.onNoteOn?(d1, Double(d2) / 127.0) }
        case 0x80, 0x90:                                   // note-off (or velocity-0 note-on)
            DispatchQueue.main.async { self.onNoteOff?(d1) }
        default: break
        }
    }

    private func handleRealtime(_ status: UInt8, hostTime: UInt64) {
        switch status {
        case 0xF8:     // clock — the timestamp travels with it, so main-queue delay costs nothing
            DispatchQueue.main.async { self.onClockPulse?(hostTime) }
        case 0xFA: DispatchQueue.main.async { self.onTransport?(.start) }
        case 0xFB: DispatchQueue.main.async { self.onTransport?(.cont) }
        case 0xFC: DispatchQueue.main.async { self.onTransport?(.stop) }
        default: break
        }
    }
}
#endif

// ============================================================
//  DRONE (engine 6) — the chord-born drone. Sound core: Packages/PolyharmoniconCore/Sources/PHDrone
//  (self-contained C), render plumbing: VoicePool / Drone.swift. This is only the panel and the
//  musical wiring: knobs, the chord it holds (FOLLOW = the instrument's chord, KEYS = the track's
//  own notes), the climb (row up = endless rise, row down = endless fall) and the tempo.
// ============================================================

/// One DRONE track's knobs, 0…100 each, stored as a flat list so new knobs append without breaking saves.
/// Slots: DRONE page 0…7, SHAPE page 8…15, PLAY page 16 (FOLLOW/KEYS) · 17 (OCTAVE) · 18 (LEVEL) · 19 (LEAD) · 20 (WAVE) ·
/// 21 (LEAD GLIDE) · 22 (SNARL). Lists saved before the lead (19 entries) load the lead knobs at their defaults.
struct DroneTrackParams: Codable, Equatable {
    static let defaults: [Double] = [40, 0, 30, 50, 30, 30, 0, 15,      // SPREAD DETUNE DRIFT GLIDE SWIRL STRINGS BUZZ AIR
                                     60, 20, 0, 30, 50, 30, 40, 50,     // CUT RESO MODE DRIVE RISE AIRRATE ATTACK RELEASE
                                     0, 50, 50,                          // PLAY OCTAVE LEVEL
                                     60, 35, 30, 0]                      // LEAD WAVE LD GLIDE SNARL
    var v: [Double] = DroneTrackParams.defaults
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        let a = (try? c.decode([Double].self)) ?? []
        v = (0..<DroneTrackParams.defaults.count).map { i in i < a.count && a[i].isFinite ? min(100, max(0, a[i])) : DroneTrackParams.defaults[i] }
    }
    func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(v) }
    subscript(i: Int) -> Double {
        get { i >= 0 && i < v.count ? v[i] : 0 }
        set { if i >= 0 && i < v.count { v[i] = min(100, max(0, newValue)) } }
    }
    var keys: Bool { v[16] >= 50 }
    var octave: Int { min(4, Int(v[17] / 20)) - 2 }
    var bandpass: Bool { v[10] >= 50 }
    var settings: DroneSettings {
        var s = DroneSettings()
        func f(_ i: Int) -> Float { Float(v[i] / 100) }
        s.spread = f(0); s.detune = f(1); s.drift = f(2); s.glide = f(3); s.swirl = f(4); s.strings = f(5); s.buzz = f(6); s.air = f(7)
        s.cut = f(8); s.reso = f(9); s.bandpass = bandpass; s.drive = f(11); s.rise = f(12); s.airRate = f(13); s.attack = f(14); s.release = f(15)
        s.level = f(18)
        s.lead = f(19); s.leadWave = f(20); s.leadGlide = f(21); s.snarl = f(22)
        return s
    }
}

extension AppState {
    static let dronePageNames = ["DRONE", "SHAPE", "PLAY"]
    static let droneLabels = ["SPREAD", "DETUNE", "DRIFT", "GLIDE", "SWIRL", "STRINGS", "BUZZ", "AIR",
                              "CUT", "RESO", "MODE", "DRIVE", "RISE", "AIR RATE", "ATTACK", "RELEASE",
                              "PLAY", "OCTAVE", "LEVEL", "LEAD", "WAVE", "LD GLIDE", "SNARL"]

    /// A track whose sound is the DRONE engine (melodic or chord track; drums and textures never are).
    func droneTrack(_ t: Int) -> Bool {
        t >= 0 && t < trackEngine.count && t < trackTypes.count && trackEngine[t] == 6 && trackTypes[t] != "drum" && trackTypes[t] != "texture"
    }

    /// The droneParams slot that encoder i drives on the current page (nil = not a DRONE page / unused knob).
    private func droneSlot(_ i: Int) -> Int? {
        guard droneTrack(track), i >= 0, i < 8 else { return nil }
        switch soundPage() {
        case "DRONE": return i
        case "SHAPE": return 8 + i
        case "PLAY":  return i < 7 ? 16 + i : -1
        default: return nil
        }
    }

    func droneValue(_ i: Int) -> Double? {
        guard let k = droneSlot(i) else { return nil }
        return k < 0 ? 0 : droneParams[track][k]
    }

    func droneReadout(_ i: Int) -> (name: String, value: String)? {
        guard let k = droneSlot(i) else { return nil }
        if k < 0 { return ("—", "") }
        return (AppState.droneLabels[k], droneValueLabel(k, droneParams[track]))
    }

    func droneValueLabel(_ k: Int, _ p: DroneTrackParams) -> String {
        let x = p[k] / 100
        func pct() -> String { "\(Int(p[k].rounded()))%" }
        func secs(_ s: Double) -> String { s < 1 ? "\(Int((s * 1000).rounded()))ms" : (s < 10 ? String(format: "%.1fs", s) : "\(Int(s.rounded()))s") }
        switch k {
        case 1: return DroneMaps.beatLabels[DroneMaps.beatStep(x)]
        case 3: let s = DroneMaps.glideSeconds(x); return s <= 0 ? "OFF" : secs(s)
        case 8: let hz = DroneMaps.cutHz(x); return hz < 1000 ? "\(Int(hz.rounded()))Hz" : String(format: "%.1fk", hz / 1000)
        case 10: return p.bandpass ? "BP" : "LP"
        case 13: return String(format: "%.2fHz", DroneMaps.airRateHz(x))
        case 14: return secs(DroneMaps.attackSeconds(x))
        case 15: return secs(DroneMaps.releaseSeconds(x))
        case 16: return p.keys ? "KEYS" : "FOLLOW"
        case 17: let o = p.octave; return o > 0 ? "+\(o)" : "\(o)"
        case 18:
            let g = 2 * x
            return g <= 0.0001 ? "-inf" : String(format: "%+.1fdB", 20 * log10(g))
        case 19: return p[k] < 0.5 ? "OFF" : pct()
        case 20:
            if x < 0.01 { return "SINE" }
            if abs(x - 0.5) < 0.01 { return "SAW" }
            if x > 0.99 { return "SQUARE" }
            return x < 0.5 ? "SIN>SAW \(Int((x * 200).rounded()))" : "SAW>SQR \(Int(((x - 0.5) * 200).rounded()))"
        case 21: let s = DroneMaps.leadGlideSeconds(x); return s <= 0 ? "OFF" : secs(s)
        case 22: return p[k] < 0.5 ? "CLEAN" : pct()
        default: return pct()
        }
    }

    func droneApply(_ i: Int, _ nb: Double) -> Bool {
        guard let k = droneSlot(i) else { return false }
        guard k >= 0 else { return true }
        let t = track
        let wasKeys = droneParams[t].keys, wasOct = droneParams[t].octave
        droneParams[t][k] = nb
        showOverlay(AppState.droneLabels[k], droneValueLabel(k, droneParams[t]))
        pushDrone()
        if droneParams[t].keys != wasKeys || droneParams[t].octave != wasOct {
            if droneParams[t].keys && !wasKeys { SynthEngine.shared.droneAllOff(track: t) }
            pushDroneChords(force: true)
        }
        objectWillChange.send()
        return true
    }

    func droneReset(_ i: Int) -> Bool {
        guard let k = droneSlot(i) else { return false }
        if k >= 0 { _ = droneApply(i, DroneTrackParams.defaults[k]) }
        return true
    }

    /// Called whenever trackEngine / trackTypes change: when the set of DRONE tracks changed, tell the render thread and
    /// hand the new drones the sounding chord (a track that left DRONE gets an empty chord = its release).
    func droneRoutingChanged() {
        var m: UInt32 = 0
        for t in 0..<min(AppState.trackCount, trackEngine.count, trackTypes.count) where droneTrack(t) { m |= 1 << UInt32(t) }
        guard m != droneRouteMask else { return }
        droneRouteMask = m
        pushDrone(); pushDroneChords(force: true)
    }

    /// Knobs, mode and tempo of every track to the render thread.
    func pushDrone() {
        let cfg: [DroneConfig] = (0..<AppState.trackCount).map { t in
            var c = DroneConfig()
            c.active = droneTrack(t)
            c.keys = droneParams[t].keys
            c.settings = droneParams[t].settings
            c.bpm = Double(bpm)
            return c
        }
        SynthEngine.shared.setDrone(cfg)
    }

    /// LEAD (FOLLOW): the track's note moved onto the held chord's own scale (the nearest scale step; when both
    /// neighbours fit, the way the line was travelling, else down). Without a held chord the note plays as written.
    func droneLeadMidi(_ t: Int, _ m: Double) -> Double {
        let prev = t >= 0 && t < droneLeadPrev.count ? droneLeadPrev[t] : nil
        if t >= 0 && t < droneLeadPrev.count { droneLeadPrev[t] = m }
        guard m.isFinite, let ref = droneNewest?.ref, let iv = Theory.scales[ref.scale] else { return m }
        let n = Int(m.rounded()), frac = m - Double(n)
        let pcs = Set(iv.map { ((ref.root + $0) % 12 + 12) % 12 })
        func fits(_ x: Int) -> Bool { pcs.contains(((x % 12) + 12) % 12) }
        if fits(n) { return m }
        let up = fits(n + 1), down = fits(n - 1)
        let out: Int
        if up && down { out = (prev.map { m > $0 } ?? false) ? n + 1 : n - 1 }
        else if up { out = n + 1 }
        else if down { out = n - 1 }
        else { out = n }
        return Double(out) + frac
    }

    /// FOLLOW: hand the newest sounding chord (its own voicing, + the track's OCTAVE) to every FOLLOW drone.
    /// A pending climb row move rides with it (rise up / fall down). Called from refreshActiveChord.
    func pushDroneChords(force: Bool = false) {
        let climb = droneClimbPending
        droneClimbPending = 0
        var root = -1
        if let ref = droneNewest?.ref {
            let f = Theory.freq(root: ref.root, scale: ref.scale, degree: ref.degree, octaveShift: 0)
            root = ((Int((69 + 12 * log2(f / 440)).rounded()) % 12) + 12) % 12
        }
        let freqs = droneNewest?.freqs ?? []
        for t in 0..<AppState.trackCount where droneTrack(t) || droneLastChord[t].count > 0 {
            var c = DroneChord()
            if droneTrack(t) && !droneParams[t].keys {
                let shift = 12 * Double(droneParams[t].octave)
                c = DroneChord(midi: freqs.map { 69 + 12 * log2($0 / 440) + shift }, root: root)
            }
            guard force || c != droneLastChord[t] || (climb != 0 && c.count > 0) else { continue }
            droneLastChord[t] = c
            SynthEngine.shared.droneChord(track: t, chord: c, climb: c.count > 0 ? climb : 0, atSample: schedSample)
        }
    }
}
