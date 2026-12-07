pragma Singleton
import QtQuick

// The desktop sequencer's VIEWPORT: how many steps the piano roll, the drum grid and the chord roll show at once, and where that
// window starts. It is pure view state — never saved, never sent to the instrument except through the same PAGE call the hardware's
// 16-column window uses — so choosing 16 / 32 / 64 can never change a note, a length or a timing.
//
//   16  the detailed editing view: one bar, big cells
//   32  the normal desktop view: two bars (a musical overview that is still comfortable to edit in)
//   64  the structural view: the whole phrase of a long pattern
//
// The window slides in whole bars (16 steps). The track's `seqPage` (BAR 1…4) stays the single source of where it starts, so the
// hardware panel's 16-column window and the desktop agree on "the bar you are on".
QtObject {
    readonly property var options: [16, 32, 64]
    property int steps: 32                    // the chosen view
    property bool chase: true                 // the window follows the playhead when it runs off the edge

    function bars(len) { return Math.max(1, Math.ceil(len / 16)) }
    // Columns drawn: the chosen view, but never wider than the pattern's own bars (a 16-step pattern fills the bed at any setting).
    function cols(len) { return Math.min(steps, bars(len) * 16) }
    // First visible step: the window starts on the track's page bar, but never so late that it would run past the last bar.
    function first(len, page) { return Math.min(Math.max(0, page) * 16, Math.max(0, bars(len) * 16 - cols(len))) }
    // The page a pan of `dir` bars leads to (clamped to the pages that give a distinct window).
    function pageAfter(len, page, dir) {
        var last = Math.max(0, (bars(len) * 16 - cols(len)) / 16)
        return Math.max(0, Math.min(last, Math.round(first(len, page) / 16) + dir))
    }
    function canPan(len) { return bars(len) * 16 > cols(len) }
    // The page that puts step `step` inside the window.
    function pageFor(len, step) { return Math.max(0, Math.min(3, Math.floor(step / 16))) }
    function visible(len, page, step) { var f = first(len, page); return step >= f && step < f + cols(len) }
}
