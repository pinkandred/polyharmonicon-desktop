import Foundation

/// FOLLOW pitch logic, pure and deterministic (integer MIDI notes in, integer MIDI note out). The instrument keeps a
/// note's own frequency when it already belongs to the chord (so detune survives); these functions only decide WHERE a
/// note that does not belong should go. No randomness anywhere.
public enum FollowLine {
    @inline(__always) static func has(_ mask: UInt16, _ m: Int) -> Bool { mask & (1 << UInt16(((m % 12) + 12) % 12)) != 0 }

    public static func mask(pitchClasses: [Int]) -> UInt16 { pitchClasses.reduce(0) { $0 | (1 << UInt16(((($1) % 12) + 12) % 12)) } }

    /// SNAP: the nearest chord tone. When two chord tones are equally near the choice is musical, not a coin flip:
    /// not the note we just played (no stutter), else the way the source line was travelling, else down (resolution).
    public static func snap(_ m: Int, mask: UInt16, prevSrc: Int?, prevOut: Int?) -> Int {
        guard mask != 0, !has(mask, m) else { return m }
        for d in 1...6 {
            let up = has(mask, m + d), down = has(mask, m - d)
            if up && down {
                if let po = prevOut {
                    if po == m + d && po != m - d { return m - d }
                    if po == m - d && po != m + d { return m + d }
                }
                if let ps = prevSrc, ps != m { return ps < m ? m + d : m - d }
                return m - d
            }
            if up { return m + d }
            if down { return m - d }
        }
        return m
    }

    /// LINE: the player's melody stays the player's melody. On a strong step (a beat, or a held note) a non-chord note
    /// is snapped; on a weak step it passes if it moves by step from the previous output and does not rub a semitone
    /// against a chord tone.
    public static func line(_ m: Int, mask: UInt16, strong: Bool, prevSrc: Int?, prevOut: Int?) -> Int {
        guard mask != 0, !has(mask, m) else { return m }
        if !strong, let po = prevOut, abs(m - po) <= 2, !has(mask, m + 1), !has(mask, m - 1) { return m }
        return snap(m, mask: mask, prevSrc: prevSrc, prevOut: prevOut)
    }

    /// TRANSPOSE register: whole octaves to add to a chord's parallel-transposed line so the chord's root lands within
    /// −5…+6 semitones of where the key's root was (nearest root), keeping the line's shape and register.
    public static func foldOctaves(rootShift: Int) -> Int {
        let folded = (((rootShift + 5) % 12) + 12) % 12 - 5
        return (folded - rootShift) / 12
    }
}
