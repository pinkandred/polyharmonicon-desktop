import QtQuick

// What the selected effect does, drawn from its real parameters (reverb space, delay taps, saturation curve,
// compressor transfer curve, bit-crusher staircase).
Canvas {
    id: v
    property string type: "none"
    property string mode: ""
    property var names: []           // parameter names of the current mode, in slot order
    property var vals: []            // 0…100
    property real tone: 50
    property var viz: []             // extra data from the engine's own tables (MULTI-TAP: [{t, g, s}] of the pattern)
    property color tint: Theme.track[6]
    onTypeChanged: requestPaint(); onModeChanged: requestPaint(); onNamesChanged: requestPaint(); onValsChanged: requestPaint(); onToneChanged: requestPaint(); onVizChanged: requestPaint()
    onWidthChanged: requestPaint(); onHeightChanged: requestPaint()
    function pv(n, d) { var i = names.indexOf(n); return i >= 0 && vals.length > i ? vals[i] : d }
    onPaint: {
        var g = getContext("2d"); g.reset()
        var W = width, H = height, c = Qt.color(tint)
        g.fillStyle = "rgba(0,0,0,0.20)"; g.fillRect(0, 0, W, H)
        g.strokeStyle = "rgba(90,150,140,0.13)"; g.lineWidth = 1
        for (var i = 1; i < 4; i++) { g.beginPath(); g.moveTo(0, H * i / 4); g.lineTo(W, H * i / 4); g.stroke() }
        g.strokeStyle = tint; g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.22); g.lineWidth = Math.max(1.8, Theme.u * 1.8); g.lineJoin = "round"; g.shadowColor = Qt.rgba(c.r, c.g, c.b, 0.9); g.shadowBlur = 8 * Theme.u
        var pad = 12 * Theme.u
        if (type === "reverb" && (mode === "hall2" || mode === "plate2" || mode === "spring2" || mode === "shimmer2")) {
            // The reverb family, drawn from the same maps the engine uses (RVMap): time runs left → right over 0…6 s.
            var w = W - 2 * pad, hh = H - 2 * pad, span = 6.0
            var X = function (t) { return pad + Math.min(1, t / span) * w }
            var decayK = pv("DECAY", 50), mixK = pv("MIX", 30)
            var pre = 0.2 * Math.pow(pv("PREDLY", 0) / 100, 2)
            if (mode === "spring2") {
                var gain = 0.45 + 0.48 * Math.pow(decayK / 100, 0.9), td = 0.028 + 0.072 * pv("LENGTH", 45) / 100, a1 = 0.30 + 0.44 * pv("CHIRP", 55) / 100
                for (var n = 1; n * td < span; n++) {                      // every pulse is a rising chirp (low frequencies first, highs after)
                    var amp = Math.pow(gain, n - 1); if (amp < 0.03) break
                    g.beginPath()
                    var sweep = Math.min(0.9 * td, 0.35 * td * (a1 / 0.54)) * (1 + n * 0.12)
                    for (var k = 0; k <= 12; k++) { var f = k / 12, tt = n * td + sweep * f * f, yy = H - pad - (0.12 + 0.8 * f) * hh * (0.35 + 0.65 * amp)
                        if (k) g.lineTo(X(tt), yy); else g.moveTo(X(tt), yy) }
                    g.stroke()
                }
            } else if (mode === "shimmer2") {
                var t60s = 1.2 * Math.pow(25 / 1.2, decayK / 100), pi = Math.round(pv("PITCH", 50) / 100 * 6), amt = pv("AMOUNT", 50) / 100 * 0.85
                var up = [-12, 5, 7, 12, 19, 24, 12][pi]
                for (var L = 0; L < 5; L++) {                              // each layer = one more trip through the shifter, one interval higher
                    var lev = Math.pow(amt, L) * (L ? 0.9 : 1), lift = L * (Math.abs(up) / 24) * 0.17 * (up < 0 ? -1 : 1)
                    if (lev < 0.03) break
                    g.globalAlpha = 0.35 + 0.65 * (1 - L / 5); g.beginPath()
                    for (var x2 = 0; x2 <= w; x2 += 3) {
                        var t2 = x2 / w * span, delay = L * 0.35, e = t2 < delay ? 0 : Math.exp(-6.9 * (t2 - delay) / t60s) * Math.min(1, (t2 - delay) / 0.4)
                        var y2 = H - pad - Math.max(0, Math.min(1, e * lev * (0.4 + mixK / 120))) * hh * 0.85 - (L ? Math.abs(lift) * hh * 1.2 : 0) * (up < 0 ? -1 : 1)
                        if (x2) g.lineTo(pad + x2, y2); else g.moveTo(pad + x2, y2)
                    }
                    g.stroke()
                }
                g.globalAlpha = 1
            } else {
                var t60 = mode === "hall2" ? 0.3 * Math.pow(20 / 0.3, decayK / 100) : 0.25 * Math.pow(32, decayK / 100)
                g.beginPath(); g.moveTo(X(pre), H - pad)
                var seed = mode === "plate2" ? 3.7 : 1.3
                for (var x = 0; x <= w; x += 2) {
                    var t = x / w * span; if (t < pre) continue
                    var env = Math.exp(-6.9 * (t - pre) / t60)
                    var rise = mode === "plate2" ? 1 : Math.min(1, (t - pre) / (0.03 + 0.06 * pv("SIZE", 55) / 100 * 2))
                    var tex = 0.82 + 0.18 * Math.sin(t * 310 * seed + Math.sin(t * 97))
                    g.lineTo(pad + x, H - pad - Math.min(1, env * rise * (0.3 + mixK / 130)) * tex * hh * 0.9)
                }
                g.stroke(); g.lineTo(W - pad, H - pad); g.lineTo(X(pre), H - pad); g.closePath(); g.fill()
                if (mode === "hall2") {                                    // early reflections (the room's first echoes), spaced by SIZE
                    g.fillStyle = Qt.rgba(1, 0.92, 0.7, 0.85)
                    var sz = 0.4 * Math.pow(5, pv("SIZE", 55) / 100)
                    for (var kq = 0; kq < 9; kq++) { var tt2 = pre + (0.022 + kq * 0.011 * (1 + 0.3 * kq)) * sz, eh2 = (0.62 - kq * 0.055) * hh * 0.7
                        g.fillRect(X(tt2), H - pad - eh2, Math.max(2, Theme.u * 2), eh2) }
                }
            }
            g.fillStyle = Qt.rgba(1, 0.92, 0.7, 0.9)                       // the dry hit
            g.fillRect(X(0), pad, Math.max(3, Theme.u * 3), hh)
        } else if (type === "reverb") {
            var decay = pv("DECAY", 50), size = pv("SIZE", pv("BRIGHT", 50)), mix = pv("MIX", 35)
            // impulse response: early reflections then an exponential tail
            var tail = 0.25 + decay / 100 * 0.72
            g.beginPath(); g.moveTo(pad, H - pad)
            for (var xo = 0; xo <= W - 2 * pad; xo += 2) {
                var to = xo / (W - 2 * pad)
                var yo = Math.exp(-to / (tail * 0.42)) * (0.25 + mix / 200) * (0.6 + 0.4 * Math.abs(Math.sin(to * 90 + size / 10)))
                g.lineTo(pad + xo, H - pad - yo * (H - 2 * pad) * 1.6)
            }
            g.stroke()
            g.lineTo(W - pad, H - pad); g.lineTo(pad, H - pad); g.closePath(); g.fill()
            // early reflections
            g.fillStyle = Qt.rgba(1, 0.92, 0.7, 0.85)
            for (var ko = 0; ko < 7; ko++) { var exo = pad + (0.02 + ko * (0.03 + size / 100 * 0.05)) * (W - 2 * pad); var eho = (0.7 - ko * 0.08) * (H - 2 * pad) * 0.6
                g.fillRect(exo, H - pad - eho, Math.max(2, Theme.u * 2), eho) }
        } else if (type === "delay" && ["tape2", "multitap2", "slap2", "reverse2", "pitch2", "gran2"].indexOf(mode) >= 0) {
            // The delay family, drawn from the same maps the engines use (DLMap): time runs left → right, the dry hit is the bright bar at 0.
            var dw = W - 2 * pad, dh = H - 2 * pad
            var timeK = pv("TIME", 50), fbk = pv("FBACK", 30) / 100
            var dry = function () { g.fillStyle = Qt.rgba(1, 0.92, 0.7, 0.95); g.fillRect(pad, pad, Math.max(3, Theme.u * 3), dh) }
            var bar = function (x, hFrac, a, yOff) { g.fillStyle = Qt.rgba(c.r, c.g, c.b, a); var hh2 = dh * hFrac; g.fillRect(x, (H - hh2) / 2 + (yOff || 0), Math.max(3, Theme.u * 3), hh2) }
            if (mode === "tape2") {                                   // three playback heads 1 : 2 : 3, repeats every pass round the loop, darker and lower each pass
                var t1 = 0.045 * Math.pow(0.7 / 0.045, timeK / 100), mask = [1, 2, 4, 3, 6, 5, 7][Math.round(pv("HEADS", 50) / 100 * 6)]
                var loopG = 1.16 * Math.pow(fbk, 1.15), span = 3.2 * 0.7 * 1.0
                dry()
                var tw = Math.min(span, 4 * t1 * 3)
                for (var pass = 0; pass < 8; pass++) for (var hd = 1; hd <= 3; hd++) {
                    if (!(mask & (1 << (hd - 1)))) continue
                    var tt3 = (pass * 3 + hd) * t1 * (pass ? 1 : 1); var tx = pad + tt3 / tw * dw
                    if (tx > W - pad) continue
                    var lv = Math.pow(Math.min(1.05, loopG), pass) * (0.85 - 0.2 * pass * 0.1)
                    if (lv < 0.03) continue
                    bar(tx, 0.12 + 0.8 * Math.min(1, lv), 0.3 + 0.7 * Math.min(1, lv), pass * Theme.u * 1.5)
                }
            } else if (mode === "multitap2") {
                dry()
                var maxT = 0; for (var q = 0; q < viz.length; q++) maxT = Math.max(maxT, viz[q].t)
                for (var q2 = 0; q2 < viz.length; q2++) {
                    var tx2 = pad + (viz[q2].t / Math.max(0.001, maxT * 1.12)) * dw
                    bar(tx2, 0.1 + 0.8 * viz[q2].g, 0.4 + 0.6 * viz[q2].g, viz[q2].s * dh * 0.16)
                }
            } else if (mode === "slap2") {                            // primary repeat, a darker secondary at 1.6 T, a hint of regeneration
                var ts = 0.02 * Math.pow(10, timeK / 100), sc = 0.26
                dry()
                var px = pad + ts / sc * dw; bar(px, 0.8, 0.95, -dh * 0.06)
                bar(pad + 1.6 * ts / sc * dw, 0.34, 0.45, dh * 0.08)
                var rg = fbk * 0.62
                for (var rr = 2; rr < 5; rr++) { var xr = pad + rr * ts / sc * dw; if (xr < W - pad && rg * Math.pow(rg, rr - 2) > 0.03) bar(xr, 0.8 * Math.pow(rg, rr - 1), 0.4, 0) }
            } else if (mode === "reverse2") {                         // each window plays back-to-front: a swell that ends on its own onset
                var wsec = 0.08 * Math.pow(25, timeK / 100), ws = Math.min(0.5, wsec / 4.2)
                dry()
                var blend = pv("BLEND", 40) / 100
                for (var k2 = 0; k2 < 3; k2++) {
                    var x0 = pad + (k2 * ws * 1.0 + ws * 1.0) * dw / 1.0 * 1.0, x1 = x0 + ws * dw
                    if (x0 > W - pad) break
                    g.beginPath(); g.moveTo(x0, H - pad); g.lineTo(Math.min(W - pad, x1 - blend * ws * dw * 0.3), pad + dh * 0.1); g.lineTo(Math.min(W - pad, x1), H - pad); g.closePath()
                    g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.3 + 0.12 * (2 - k2)); g.fill(); g.stroke()
                }
            } else if (mode === "pitch2") {                           // echoes at n·T; the stack climbs by the interval each pass
                var tp = 0.1 * Math.pow(10, timeK / 100), semis = [-12, -7, -5, -4, 4, 5, 7, 12, 12, 7][Math.round(pv("PITCH", 78) / 100 * 9)]
                var chain = pv("CHAIN", 50) < 34 ? 0 : (pv("CHAIN", 50) < 67 ? 1 : 2)
                dry()
                for (var n3 = 1; n3 < 8; n3++) {
                    var xn = pad + n3 * tp / (6 * tp) * dw * 0.8; if (xn > W - pad) break
                    var lvl = Math.pow(pv("FBACK", 45) / 100 * 0.88, n3 - 1) * 0.9; if (lvl < 0.04) break
                    var st2 = chain === 0 ? 1 : (chain === 1 ? n3 : (n3 % 2))
                    bar(xn, 0.14 + 0.5 * lvl, 0.35 + 0.65 * lvl, -(st2 * semis / 12) * dh * 0.2 + (chain === 1 ? 0 : 0))
                }
            } else {                                                  // gran2: a field of grains — x = source position, width = size, height = pitch, lines = direction
                var gl = 0.005 * Math.pow(160, pv("GRAIN", 55) / 100), ov = 0.2 * Math.pow(80, pv("DENS", 53) / 100)
                var pit = Math.round(pv("PITCH", 23) / 100 * 13), revP = pv("DIR", 0) / 100, sctr = pv("SCATTER", 20) / 100
                var ngr = Math.min(40, Math.max(2, Math.round(ov * 3.5)))
                var seed = 7
                var rnd = function () { seed = (seed * 16807) % 2147483647; return seed / 2147483647 }
                dry()
                var cx = pad + 4 * Math.sqrt(timeK / 100) / 4.2 * dw * 0.9
                for (var q3 = 0; q3 < ngr; q3++) {
                    var gx = cx + (q3 / ngr - 0.5) * dw * 0.5 + (rnd() - 0.5) * sctr * dw * 0.4
                    var gw = Math.max(3, gl / 0.9 * dw * 0.5)
                    var st = pit <= 6 ? [-12, -7, -5, 0, 5, 7, 12][pit] : (pit === 13 ? (rnd() * 24 - 12) : [-12, 0, 12, 7, 5, -5][Math.floor(rnd() * 6)])
                    var gy = H / 2 - st / 12 * dh * 0.28 + (rnd() - 0.5) * 3
                    var rev = rnd() < revP
                    g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.22 + 0.5 * rnd())
                    g.fillRect(Math.max(pad, Math.min(W - pad - gw, gx - gw / 2)), gy - 3 * Theme.u, gw, 6 * Theme.u)
                    g.strokeStyle = rev ? "rgba(255,233,160,0.9)" : "rgba(255,255,255,0.0)"
                    g.beginPath(); g.moveTo(gx + gw / 2, gy - 6 * Theme.u); g.lineTo(gx - gw / 2, gy - 6 * Theme.u); g.stroke()
                }
                g.strokeStyle = tint
            }
        } else if (type === "delay") {
            var time = pv("TIME", 50), fb = pv("FBACK", 40), mix2 = pv("MIX", 35)
            var spacing = 0.05 + time / 100 * 0.32
            var taps = 1 + Math.min(9, Math.floor(fb / 12))
            g.fillStyle = Qt.rgba(1, 0.92, 0.7, 0.95)
            g.fillRect(pad, pad, Math.max(3, Theme.u * 3), H - 2 * pad)                                      // dry hit
            for (var n = 1; n <= taps; n++) {
                var tx = pad + n * spacing * (W - 2 * pad), a = Math.pow(fb / 100 * 0.92, n - 1) * (0.35 + mix2 / 160)
                if (tx > W - pad) break
                var pp = mode === "pingpong" && n % 2 === 0
                g.fillStyle = Qt.rgba(c.r, c.g, c.b, 0.35 + 0.65 * a)
                var hh = (H - 2 * pad) * (0.15 + 0.75 * a)
                g.fillRect(tx, (H - hh) / 2 + (pp ? -H * 0.10 : mode === "pingpong" ? H * 0.10 : 0), Math.max(3, Theme.u * 3), hh)
            }
        } else if (type === "distortion" && (mode === "tapesat2" || mode === "dist2" || mode === "fuzz2" || mode === "crush2")) {
            // The distortion family, drawn from the same maps the engine uses (DSMap). Left: the transfer curve (input → output, both ±1 of full scale
            // for the clippers; tape level for the medium). Below it a short burst of the input and what comes out.
            var w2 = W - 2 * pad, h2 = H - 2 * pad
            var sx = function (x) { return pad + (x + 1) / 2 * w2 }, sy = function (y) { return pad + (1 - (y + 1) / 2) * h2 }
            g.strokeStyle = "rgba(255,255,255,0.14)"; g.lineWidth = 1
            g.beginPath(); g.moveTo(pad, H / 2); g.lineTo(W - pad, H / 2); g.moveTo(W / 2, pad); g.lineTo(W / 2, H - pad); g.stroke()
            g.strokeStyle = tint; g.lineWidth = Math.max(1.8, Theme.u * 1.8)
            var lerpDB = function (a, b, k) { return a + (b - a) * k / 100 }
            if (mode === "tapesat2") {
                // TAPE: record level in dB re the reference (x axis, 0…+30), output compression (y: gain re small signal). Three curves: bass / mid / treble through the FOCUS emphasis.
                var dB = -6 + pv("DRIVE", 40) * 0.30, kn = 1.6 + pv("KNEE", 35) / 100 * 2.6, bs = (pv("BIAS", 50) - 50) / 50, fc = (pv("FOCUS", 50) - 50) / 50
                var under = Math.max(0, -bs), over = Math.max(0, bs), pp = kn + 1.2 * over, dz = 0.25 * under
                var hfDB = 6 + 12 * Math.max(0, fc) - 6 * Math.max(0, -fc), lfDB = 9 * Math.max(0, -fc)
                var curves = [["rgba(130,190,255,0.85)", lfDB, "bass"], [Qt.rgba(1, 1, 1, 0.7), 0, "mid"], ["rgba(255,170,110,0.9)", hfDB, "treble"]]
                for (var ci = 0; ci < 3; ci++) {
                    g.strokeStyle = curves[ci][0]; g.beginPath()
                    for (var px = 0; px <= w2; px += 2) {
                        var lv = -24 + (px / w2) * 54                         // signal level at the tape input, dB re reference
                        var a = Math.pow(10, (lv + curves[ci][1]) / 20)
                        var vv = dz > 0 ? a * (a * a / (a * a + dz * dz)) : a
                        var u = vv * Math.pow(10, dB / 20), y = u / Math.pow(1 + Math.pow(Math.abs(u) / 7, pp), 1 / pp)
                        var comp = 20 * Math.log(Math.max(1e-6, y / Math.max(1e-6, u))) / Math.LN10          // dB of gain reduction (≤ 0)
                        var yy = pad + Math.min(1, -comp / 24) * h2
                        if (px) g.lineTo(pad + px, yy); else g.moveTo(pad + px, yy)
                    }
                    g.stroke()
                }
                g.fillStyle = Qt.rgba(1, 1, 1, 0.5); g.font = Math.round(10 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "left"
                g.fillText("gain reduction vs level  ·  bass / mid / treble  ·  DRIVE " + (dB >= 0 ? "+" : "") + dB.toFixed(0) + " dB", pad + 4, H - pad * 0.35)
            } else if (mode !== "crush2") {
                var gdb = mode === "dist2" ? pv("DRIVE", 45) * 0.42 : 6 + pv("GAIN", 60) * 0.40, gl = Math.pow(10, gdb / 20)
                var f1
                if (mode === "dist2") {
                    var cp = 1.5 * Math.pow(8, pv("CLIP", 40) / 100), off = 0.55 * pv("SYM", 0) / 100
                    var cf = function (u) { var a = Math.abs(u); return a < 1e-4 ? u : u / Math.pow(1 + Math.pow(a, cp), 1 / cp) }
                    f1 = function (x) { return (cf(x * gl * 0.12 + off) - cf(off)) * 1.0 }
                } else {
                    var bb = pv("BIAS", 50), bias = (bb - 50) / 50 * (bb < 50 ? 0.5 : 0.35), m = 0.9 - pv("CUT", 40) / 100 * 0.78, sag = pv("STARVE", 25) / 100 * 0.5
                    var st = function (u, mm) { return u >= 0 ? Math.tanh(u) : -mm * Math.tanh(-u / mm) }
                    var gs = Math.sqrt(gl * 0.12)
                    f1 = function (x) { var o1 = bias - sag * Math.min(1, Math.abs(x) * gl * 0.25); var s = st(x * gs + o1, m) - st(o1, m); var o2 = bias * 0.5 - sag * 0.5 * Math.min(1, Math.abs(x) * gl * 0.25); return st(s * gs * 0.6 + o2, m) - st(o2, m) }
                }
                g.beginPath()
                for (var qx = 0; qx <= w2; qx += 2) {
                    var xin = (qx / w2) * 2 - 1, yo = Math.max(-1, Math.min(1, f1(xin)))
                    if (qx) g.lineTo(pad + qx, sy(yo)); else g.moveTo(pad + qx, sy(yo))
                }
                g.stroke()
                // a burst of a decaying sine and what the curve makes of it, underneath
                var bh = h2 * 0.28, by = H - pad - bh / 2
                g.strokeStyle = "rgba(255,255,255,0.22)"; g.beginPath()
                for (var tx = 0; tx <= w2; tx += 2) { var ph = tx / w2, xi = 0.8 * Math.exp(-ph * 2.2) * Math.sin(ph * 6.283 * 9); if (tx) g.lineTo(pad + tx, by - xi * bh / 2); else g.moveTo(pad + tx, by - xi * bh / 2) }
                g.stroke(); g.strokeStyle = tint; g.beginPath()
                for (var tx2 = 0; tx2 <= w2; tx2 += 2) { var ph2 = tx2 / w2, xj = 0.8 * Math.exp(-ph2 * 2.2) * Math.sin(ph2 * 6.283 * 9), yj = Math.max(-1, Math.min(1, f1(xj))); if (tx2) g.lineTo(pad + tx2, by - yj * bh / 2); else g.moveTo(pad + tx2, by - yj * bh / 2) }
                g.stroke()
            }
            if (mode === "crush2") {
                // BIT CRUSH: the input sine (faint) and the staircase the converter makes of it: bit depth sets the step height, sample rate the step width.
                g.strokeStyle = "rgba(0,0,0,0)"
                var bits = 1 + 15 * pv("BITS", 47) / 100, holdN = Math.pow(2, (1 - pv("RATE", 70) / 100) * 8), lev = Math.pow(2, bits)
                var drv = Math.pow(10, (-12 + pv("DRIVE", 33) * 0.36) / 20)
                g.strokeStyle = "rgba(255,255,255,0.20)"; g.lineWidth = 1; g.beginPath()
                var cyc = 2.2
                for (var ax = 0; ax <= w2; ax += 2) { var sv = 0.8 * drv * Math.sin(ax / w2 * 6.283 * cyc); sv = Math.max(-1, Math.min(1, sv)); if (ax) g.lineTo(pad + ax, H / 2 - sv * h2 / 2); else g.moveTo(pad + ax, H / 2 - sv * h2 / 2) }
                g.stroke(); g.strokeStyle = tint; g.lineWidth = Math.max(1.8, Theme.u * 1.8); g.beginPath()
                var held = 0, acc = 1, pxPerSample = w2 / (Math.min(60, 48000 * 0.0045 * 2 * cyc / 2.2))
                for (var bx = 0; bx <= w2; bx += 1) {
                    acc += 1 / pxPerSample
                    if (acc >= holdN) { acc -= holdN; var s3 = 0.8 * drv * Math.sin(bx / w2 * 6.283 * cyc); s3 = Math.max(-1, Math.min(1, s3)); held = Math.floor(s3 * lev / 2 + 0.5) / (lev / 2) }
                    var cy2 = H / 2 - held * h2 / 2
                    if (bx) g.lineTo(pad + bx, cy2); else g.moveTo(pad + bx, cy2)
                }
                g.stroke()
                g.fillStyle = Qt.rgba(1, 1, 1, 0.5); g.font = Math.round(10 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "left"
                var rhz = 48000 * Math.pow(2, -(1 - pv("RATE", 70) / 100) * 8)
                g.fillText(bits.toFixed(1) + " BIT  ·  " + (rhz >= 1000 ? (rhz / 1000).toFixed(1) + " kHz" : rhz.toFixed(0) + " Hz"), pad + 4, pad + 12 * Theme.u)
            }
        } else if (type === "distortion") {
            var drive = pv("DRIVE", pv("SAT", pv("GAIN", pv("SHAPE", 50)))), bias = pv("BIAS", pv("SYM", 50))
            var gain = 1 + drive / 100 * 9, b = (bias - 50) / 100 * 0.6
            g.beginPath()
            for (var px = 0; px <= W - 2 * pad; px += 2) {
                var xin = (px / (W - 2 * pad)) * 2 - 1
                var yout = mode === "fuzz" ? Math.max(-1, Math.min(1, Math.tanh(xin * gain * 1.4 + b) * 1.2)) : mode === "soft" ? Math.tanh(xin * gain) / Math.tanh(gain) : Math.tanh(xin * gain + b) - Math.tanh(b)
                yout = Math.max(-1, Math.min(1, yout))
                var yy = H / 2 - yout * (H / 2 - pad)
                if (px) g.lineTo(pad + px, yy); else g.moveTo(pad + px, yy)
            }
            g.stroke()
            g.strokeStyle = "rgba(255,255,255,0.15)"; g.beginPath(); g.moveTo(pad, H - pad); g.lineTo(W - pad, pad); g.stroke()
            // an input sine underneath, so the eye sees what is being bent
            g.strokeStyle = Qt.rgba(1, 1, 1, 0.22); g.beginPath()
            for (var qx = 0; qx <= W - 2 * pad; qx += 3) { var yq = H - pad * 0.5 - (0.5 + 0.5 * Math.sin(qx / (W - 2 * pad) * 6.283 * 2)) * pad * 1.3; if (qx) g.lineTo(pad + qx, yq); else g.moveTo(pad + qx, yq) }
            g.stroke()
        } else if (type === "compression") {
            var th = pv("THRESH", 50), ratio = mode === "limiter" ? 100 : pv("RATIO", 40), mk = pv("MAKEUP", 30)
            var thr = 0.15 + (100 - th) / 100 * 0.75, rt = 1 + ratio / 100 * 11
            g.beginPath()
            for (var lx = 0; lx <= 100; lx += 2) {
                var inp = lx / 100, out = inp < thr ? inp : thr + (inp - thr) / rt
                out = Math.min(1, out + mk / 100 * 0.25 * (out > 0 ? 1 : 0))
                var ax = pad + inp * (W - 2 * pad), ay = H - pad - out * (H - 2 * pad)
                if (lx) g.lineTo(ax, ay); else g.moveTo(ax, ay)
            }
            g.stroke()
            g.strokeStyle = "rgba(255,255,255,0.18)"; g.beginPath(); g.moveTo(pad, H - pad); g.lineTo(W - pad, pad); g.stroke()
            g.strokeStyle = Qt.rgba(1, 0.9, 0.6, 0.7); g.setLineDash([4, 4]); g.beginPath(); var tx2 = pad + thr * (W - 2 * pad); g.moveTo(tx2, H - pad); g.lineTo(tx2, pad); g.stroke(); g.setLineDash([])
        } else if (type === "bit-crusher") {
            var rate = pv("RATE", 50), bits = pv("BITS", 50)
            var steps = Math.max(2, Math.round(2 + bits / 100 * 30)), hold = Math.max(1, Math.round(1 + (100 - rate) / 100 * 22))
            g.strokeStyle = Qt.rgba(1, 1, 1, 0.18); g.beginPath()
            for (var sx = 0; sx <= W - 2 * pad; sx += 2) { var sv = Math.sin(sx / (W - 2 * pad) * 6.283 * 1.5); var sy = H / 2 - sv * (H / 2 - pad); if (sx) g.lineTo(pad + sx, sy); else g.moveTo(pad + sx, sy) }
            g.stroke(); g.strokeStyle = tint
            g.beginPath(); var last = 0
            for (var cx = 0; cx <= W - 2 * pad; cx += 2) {
                if (cx % (hold * 3) < 2) { var s2 = Math.sin(cx / (W - 2 * pad) * 6.283 * 1.5); last = Math.round(s2 * steps / 2) / (steps / 2) }
                var cy = H / 2 - last * (H / 2 - pad)
                if (cx) g.lineTo(pad + cx, cy); else g.moveTo(pad + cx, cy)
            }
            g.stroke()
        } else {
            g.fillStyle = Qt.rgba(1, 1, 1, 0.28); g.font = Math.round(13 * Theme.u) + "px '" + Theme.narrow + "'"; g.textAlign = "center"
            g.fillText("empty slot — pick an effect", W / 2, H / 2)
        }
    }
}
