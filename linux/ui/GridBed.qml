import QtQuick

// The recessed grid behind a sequencer. It recedes: only beat and bar divisions are visible; rows carry a
// faint tint (`rowTint`: 0 none, 1 in-scale/lighter, 2 dark row, 3 root) so the events supply the colour.
Canvas {
    id: g
    readonly property color bedColor: Theme.petrolLo
    onBedColorChanged: requestPaint()
    property int cols: 16
    property int rows: 8
    property int beat: 4
    property int firstStep: 0          // absolute step index of the first column (for bar numbering)
    property var rowTint: []           // per-row integer, top row first
    property int bar: 16
    property int disabledFrom: 9999    // columns at or beyond this local index are past the pattern length
    onFirstStepChanged: requestPaint()
    onColsChanged: requestPaint(); onRowsChanged: requestPaint(); onRowTintChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint(); onDisabledFromChanged: requestPaint()
    onPaint: {
        var c = getContext("2d"); c.reset()
        c.fillStyle = bedColor; c.fillRect(0, 0, width, height)
        var cw = width / cols, rh = height / rows
        for (var r = 0; r < rows; r++) {
            var t = rowTint.length > r ? rowTint[r] : 0
            c.fillStyle = t === 1 ? "rgba(120,190,170,0.055)" : t === 2 ? "rgba(0,0,0,0.20)" : t === 3 ? "rgba(190,164,228,0.075)" : "rgba(0,0,0,0)"
            if (t) c.fillRect(0, r * rh, width, rh)
        }
        // alternate bars carry a faint wash, so in the 32 / 64-step views the bar a note belongs to reads at a glance
        for (var b = Math.floor(firstStep / bar); b * bar < firstStep + cols; b++) {
            if (b % 2 === 0) continue
            var x0 = Math.max(0, (b * bar - firstStep) * cw), x1 = Math.min(width, ((b + 1) * bar - firstStep) * cw)
            c.fillStyle = "rgba(211,183,254,0.035)"; c.fillRect(x0, 0, x1 - x0, height)
        }
        // horizontal hairlines (very quiet)
        c.strokeStyle = "rgba(180,151,218,0.10)"; c.lineWidth = 1
        for (var r2 = 1; r2 < rows; r2++) { c.beginPath(); c.moveTo(0, Math.round(r2 * rh) + 0.5); c.lineTo(width, Math.round(r2 * rh) + 0.5); c.stroke() }
        for (var k = 1; k < cols; k++) {
            var abs = firstStep + k
            var isBar = abs % bar === 0, isBeat = abs % beat === 0
            c.strokeStyle = isBar ? "rgba(226,245,154,0.78)" : isBeat ? "rgba(186,165,214,0.52)" : "rgba(180,151,218,0.10)"
            c.lineWidth = isBar ? 1.6 : 1
            c.beginPath(); c.moveTo(Math.round(k * cw) + 0.5, 0); c.lineTo(Math.round(k * cw) + 0.5, height); c.stroke()
        }
        if (disabledFrom < cols) { c.fillStyle = "rgba(0,0,0,0.38)"; c.fillRect(disabledFrom * cw, 0, width - disabledFrom * cw, height) }
    }
}
