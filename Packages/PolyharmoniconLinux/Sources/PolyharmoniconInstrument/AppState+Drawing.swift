//  AppState+Drawing.swift
//  Pencil / touch wavetable drawing.
//
//  Split out of AppState.swift (2026-07-07). This is the first slice of the monolith
//  into concern-scoped `extension AppState` files. Drawing was chosen first because it
//  is a genuine leaf: it touches no file-scoped `private` state and calls no `private`
//  helpers, so it moves cleanly with zero visibility promotions.
//
//  The drawing-related stored properties (drawFrames, drawActiveFrame, drawCanvasSize,
//  drawTarget, drawEditingId) stay in AppState.swift — stored properties cannot live in
//  an extension — but are `internal`, so these methods reach them across files fine.

import Foundation
import PolyharmoniconCore
#if canImport(SwiftUI) && !POLYHARMONICON_DESKTOP
import SwiftUI
#endif

extension AppState {
    /// Open the canvas for a track/osc. If that osc already points at a drawn table, edit it (strokes
    /// can't be recovered, so editing starts blank but overwrites that table on finish).
    func beginDrawing(track t: Int, osc: Int) {
        drawTarget = (t, osc)
        let id = oscWavetable[t][osc]
        if let wt = wavetable(id), !wt.isCurated {
            drawEditingId = id
            drawFrames = Array(repeating: [], count: max(1, wt.frameCount))
        } else {
            drawEditingId = nil
            drawFrames = [[]]
        }
        drawActiveFrame = 0
        drawingOpen = true
    }

    func drawAddFrame() {
        guard drawFrames.count < kWavetableMaxFrames else { return }
        drawFrames.append([])
        drawActiveFrame = drawFrames.count - 1
    }
    func drawUndoStroke() {
        guard drawActiveFrame < drawFrames.count, !drawFrames[drawActiveFrame].isEmpty else { return }
        drawFrames[drawActiveFrame].removeLast()
    }
    func drawClearFrame() {
        guard drawActiveFrame < drawFrames.count else { return }
        drawFrames[drawActiveFrame] = []
    }
    func drawCommitStroke(_ pts: [CGPoint]) {
        guard drawActiveFrame < drawFrames.count, pts.count > 1 else { return }
        drawFrames[drawActiveFrame].append(pts)
    }

    /// Phase 2→3: rasterize each drawn frame → band-limit (Phase 3) → assemble a table → save/assign.
    func finishDrawing() {
        let w = drawCanvasSize.width, h = drawCanvasSize.height
        var frames: [[Float]] = []
        for strokes in drawFrames {
            let raw = WavetableDSP.cycleFromStrokes(strokes, width: w, height: h)
            // A blank frame becomes a flat (silent-ish) cycle; keep it so frame count stays intentional.
            frames.append(WavetableDSP.bandlimit(raw))
        }
        if frames.isEmpty { drawingOpen = false; return }
        let (t, osc) = drawTarget
        let id: Int
        if let editing = drawEditingId {
            overwriteTable(id: editing, frames: frames); id = editing
        } else {
            id = addDrawnTable(frames: frames)
        }
        // Assign + switch the osc/track to wavetable so the drawing is immediately playable.
        oscWavetable[t][osc] = id
        if trackEngine[t] != 1 { setTrackEngine(t, 1) } else { oscType[t][osc] = 1 }
        // Snap the osc1↔osc2 morph fully onto the osc just drawn, otherwise the default 0.5 mix
        // blends the new table 50/50 with the other osc's curated table and masks the drawing.
        // The touch strip still re-blends the two oscs afterward.
        oscMorph[t] = (osc == 0) ? 0 : 1
        pushMorph()
        drawingOpen = false
    }
}
