import SwiftUI
import PoljeNieukCore

// MARK: - five braids: what's playing, and five faders that play one setting of all five voices.
// Stretch the box and it shows more, like the page it came from: taller — volume faders, then every setting of
// every voice as small bars; wider — the algorithms, the chords and a keyboard of what's playing at the side.

final class FiveBraidsDisplay: NativeDisplay {
    private typealias L = FiveBraidsLayout
    private func clampIndex(_ v: Float, _ n: Int) -> Int { v.isFinite ? min(max(Int(v.rounded()), 0), n - 1) : 0 }

    private static let headH: CGFloat = 22, numH: CGFloat = 28, valH: CGFloat = 16
    private static let volH: CGFloat = 6 + 44 + 16            // gap, the volume bar, its value
    private static let onH: CGFloat = 6 + 20                  // gap, the voice's on / off switch
    private static let rowH: CGFloat = 19                     // one setting: name and value, its bar under
    private static let allH: CGFloat = 8 + CGFloat(L.perVoice) * rowH
    private static let minBar: CGFloat = 90
    private static let cellH: CGFloat = 18                    // side panel buttons
    private static let keysH: CGFloat = 56
    private static let editH: CGFloat = 8 + 18 + 10          // gap, the selected / all switch, a gap before the rows (the box's foot)

    /// what the faders control (a per-voice setting: 0 freq … 10 rate)
    private var which: Int { min(max(Int((node.params["faders"] ?? 0).rounded()), 0), L.perVoice - 1) }
    private var selected: Int { min(max(Int((node.params["sel"] ?? 0).rounded()), 0), L.voices - 1) }
    private func isOn(_ k: Int) -> Bool { (node.params["o\(k + 1)"] ?? 1) > 0.5 }
    private var editsAll: Bool { (node.params["all"] ?? 0) > 0.5 }
    /// five plaits: the same box, its own engines and settings (harmonics, lpg colour where braids has bits, rate)
    private var plaits: Bool { spec.kind == "fiveplaits" }
    private var algos: [String] { plaits ? FivePlaitsLayout.algos : L.algos }
    private var voiceParams: [String] { plaits ? FivePlaitsLayout.voiceParams : L.voiceParams }

    // MARK: layout

    private struct Geo {
        var main: CGRect
        var cols: [CGRect] = []
        /// per voice, top to bottom: its number (select), the fader, its value, volume, the on / off switch
        var nums: [CGRect] = [], bars: [CGRect] = [], vals: [CGRect] = []
        var vols: [CGRect] = [], volVals: [CGRect] = [], ons: [CGRect] = []
        /// [voice][setting]: the whole row (name, value, bar)
        var rows: [[CGRect]] = []
        var side: CGRect?
        var algos: [CGRect] = [], chords: [CGRect] = [], keys: CGRect?
        var algoLabel: CGPoint?, chordLabel: CGPoint?
        /// across the foot: what a change to one voice moves — that voice / all five
        var editOne: CGRect = .zero, editAll: CGRect = .zero
    }

    /// Height a grid of n buttons in so many columns takes, its label and the gap after it included.
    private static func gridH(_ n: Int, cols: Int) -> CGFloat { 14 + CGFloat((n + cols - 1) / cols) * cellH + 10 }

    private func geo(_ r0: CGRect) -> Geo {
        // a gutter down each side for the voices' own ports and their numbers
        let full = r0.insetBy(dx: BoxLayout.fiveBraidsGutter, dy: 0)
        let r = CGRect(x: full.minX, y: full.minY, width: full.width, height: full.height - Self.editH)
        var g = Geo(main: r)
        let ey = full.maxY - 28
        let bw = min((full.width - 4) / 2, 140)
        g.editOne = CGRect(x: full.minX, y: ey, width: bw, height: 18)
        g.editAll = CGRect(x: g.editOne.maxX + 4, y: ey, width: bw, height: 18)
        var sideBySide = false
        // wide: a panel at the side for the algorithms and chords, and the keyboard right across the bottom
        if r.width >= 520 {
            var h = r.height
            if h >= 300 {
                g.keys = CGRect(x: r.minX, y: r.maxY - Self.keysH, width: r.width, height: Self.keysH)
                h -= Self.keysH + 12
            }
            // algorithms and chords in one grid of equal cells, six across, the chords under the algorithms;
            // a short, wide box puts them side by side instead
            let sideH = h - Self.headH
            let stacked = Self.gridH(algos.count, cols: 6) + Self.gridH(L.chords.count + 1, cols: 6)
            sideBySide = stacked > sideH && r.width >= 820
            let sw = sideBySide ? min(r.width * 0.5, 620) : min(max(r.width * 0.42, 300), 440)
            g.side = CGRect(x: r.maxX - sw, y: r.minY + Self.headH, width: sw, height: h - Self.headH)
            g.main = CGRect(x: r.minX, y: r.minY, width: r.width - sw - 18, height: h)
        }
        let m = g.main
        let top = m.minY + Self.headH, h = m.maxY - top
        let base = Self.numH + Self.valH + Self.minBar + Self.onH
        let hasVol = h >= base + Self.volH
        let hasAll = hasVol && h >= base + Self.volH + Self.allH
        // the room left for the two bars: the volume bar grows with it, about 40 % of it, never under 44
        let room = h - Self.numH - Self.valH - Self.onH - (hasVol ? Self.volH - 44 : 0) - (hasAll ? Self.allH : 0)
        let volBarH = hasVol ? max(44, (room * 0.4).rounded()) : 0
        let barH = max(room - volBarH, 10)
        let gap: CGFloat = 8
        let w = (m.width - gap * CGFloat(L.voices - 1)) / CGFloat(L.voices)
        for k in 0..<L.voices {
            let x = m.minX + CGFloat(k) * (w + gap)
            g.cols.append(CGRect(x: x, y: top, width: w, height: h))
            var y = top
            g.nums.append(CGRect(x: x, y: y, width: w, height: Self.numH - 4)); y += Self.numH
            g.bars.append(CGRect(x: x, y: y, width: w, height: barH)); y += barH
            g.vals.append(CGRect(x: x, y: y, width: w, height: Self.valH)); y += Self.valH
            if hasVol {
                g.vols.append(CGRect(x: x, y: y + 6, width: w, height: volBarH))
                g.volVals.append(CGRect(x: x, y: y + 6 + volBarH, width: w, height: 16)); y += Self.volH - 44 + volBarH
            }
            g.ons.append(CGRect(x: x, y: y + 6, width: w, height: Self.onH - 6)); y += Self.onH
            if hasAll {
                y += 8
                g.rows.append((0..<L.perVoice).map { CGRect(x: x, y: y + CGFloat($0) * Self.rowH, width: w, height: Self.rowH) })
            }
        }
        if let s = g.side {
            // the cells stretch to fill the panel's height (no taller than 44): the same height in both grids
            func rowsOf(_ n: Int, _ cols: Int) -> Int { (n + cols - 1) / cols }
            func grid(_ n: Int, cols: Int, ch: CGFloat, in a: CGRect) -> [CGRect] {
                let cw = (a.width + 3) / CGFloat(cols)
                return (0..<n).map { CGRect(x: a.minX + CGFloat($0 % cols) * cw, y: a.minY + 14 + CGFloat($0 / cols) * ch,
                                            width: cw - 3, height: ch - 3) }
            }
            let nA = algos.count, nC = L.chords.count + 1
            if sideBySide {
                // two panels the same width, both in as few columns as fit the height (the same count, so the cells match)
                let pw = (s.width - 16) / 2
                let ar = CGRect(x: s.minX, y: s.minY, width: pw, height: s.height)
                let cr = CGRect(x: ar.maxX + 16, y: s.minY, width: pw, height: s.height)
                for cols in 3...8 {
                    let rows = max(rowsOf(nA, cols), rowsOf(nC, cols))
                    let ch = min((s.height - 14) / CGFloat(rows), 44)
                    guard ch >= Self.cellH else { continue }
                    g.algos = grid(nA, cols: cols, ch: ch, in: ar); g.chords = grid(nC, cols: cols, ch: ch, in: cr)
                    g.algoLabel = CGPoint(x: ar.minX, y: ar.minY + 5); g.chordLabel = CGPoint(x: cr.minX, y: cr.minY + 5)
                    break
                }
            } else {
                // algorithms over chords, six across; both labels and the gap between take 14 + 14 + 10
                let rows = rowsOf(nA, 6) + rowsOf(nC, 6)
                let ch = min((s.height - 38) / CGFloat(rows), 44)
                if ch >= Self.cellH {
                    g.algos = grid(nA, cols: 6, ch: ch, in: s); g.algoLabel = CGPoint(x: s.minX, y: s.minY + 5)
                    let cy = s.minY + 14 + CGFloat(rowsOf(nA, 6)) * ch + 10
                    g.chords = grid(nC, cols: 6, ch: ch, in: CGRect(x: s.minX, y: cy, width: s.width, height: s.maxY - cy))
                    g.chordLabel = CGPoint(x: s.minX, y: cy + 5)
                } else if 14 + CGFloat(rowsOf(nA, 6)) * Self.cellH <= s.height {
                    // short: the algorithms alone
                    g.algos = grid(nA, cols: 6, ch: Self.cellH, in: s); g.algoLabel = CGPoint(x: s.minX, y: s.minY + 5)
                }
            }
        }
        return g
    }

    // MARK: drawing

    private func notes() -> [Int] {
        guard let d = live else { return [] }
        return (0..<L.voices).compactMap { k in
            (node.params["l\(k + 1)"] ?? 0.8) > 0.01 && (node.params["o\(k + 1)"] ?? 1) > 0.5 ? Int(d.readouts[k].rounded()) : nil
        }
    }

    override func parts(_ r: CGRect) -> [LivePart] {
        let m = model, nid = id
        return [part("faders", r, every: 2, signature: { [weak self] in
            guard let self else { return 0 }
            var h = LiveSig.patch(self.node)
            if let d = m.node(nid) {
                for k in 0..<L.voices {
                    LiveSig.mix(&h, Int(d.readouts[k].rounded()))
                    LiveSig.mix(&h, LiveSig.q(d.readouts[15 + k] / 48, 200))
                }
                for i in 0..<self.spec.params.count { LiveSig.mix(&h, LiveSig.q(self.spec.params[i].normalized(d.params[i]), 200)) }
            }
            LiveSig.mix(&h, self.grabbedKey)
            return LiveSig.styled(h)
        }) { [weak self] g, size in self?.draw(g, size) }]
    }

    private func value(_ i: Int) -> Float { node.params[spec.params[i].key] ?? spec.params[i].def }
    /// What's playing now: automation, CV and the lanes included (the buttons and bars show this; a drag starts from `value`).
    private func shown(_ i: Int) -> Float { live.map { $0.params[i] } ?? value(i) }
    /// The sound engine, while audio runs. Off, its values stand still, so the box shows the settings themselves
    /// (otherwise "all voices" edits, or anything done with audio off, never showed on the faders).
    private var live: DSPNode? { model.isRunning ? dsp : nil }
    /// Where voice k's setting s sits on its bar: freq also moves with the voice's own pitch inlet (an LFO on it).
    private func barValue(_ k: Int, _ s: Int) -> Float {
        let i = L.base(k) + s, v = shown(i)
        guard s == 0, let d = live else { return v }
        let p = spec.params[i]
        return min(max(v + d.readouts[15 + k], p.min), p.max)
    }

    /// A vertical bar, exactly the rows' bar stood on end: a pale track, the value in soft grey.
    private func vBar(_ g: LiveGC, _ b: CGRect, _ f: CGFloat, held: Bool) {
        let y = b.maxY - f * b.height
        if Theme.code {
            g.pixelRect(b, with: .color(Theme.fill.opacity(0.12)))
            if f > 0.001 {
                g.pixelRect(CGRect(x: b.minX, y: y, width: b.width, height: b.maxY - y),
                            with: .color(Theme.fill.opacity(Theme.inkAlpha(held ? 0.55 : 0.4))))
            }
        } else {
            g.fill(Path(b), with: .color(Theme.row))
            g.fill(Path(CGRect(x: b.minX, y: y, width: b.width, height: b.maxY - y)), with: .color(Theme.fill))
        }
    }
    /// The same lying down (the small per-setting bars).
    private func hBar(_ g: LiveGC, _ b: CGRect, _ f: CGFloat, held: Bool) {
        if Theme.code {
            g.pixelRect(b, with: .color(Theme.fill.opacity(0.12)))
            if f > 0.001 {
                g.pixelRect(CGRect(x: b.minX, y: b.minY, width: b.width * min(f, 1), height: b.height),
                            with: .color(Theme.fill.opacity(Theme.inkAlpha(held ? 0.55 : 0.4))))
            }
        } else {
            g.fill(Path(b), with: .color(Theme.row))
            g.fill(Path(CGRect(x: b.minX, y: b.minY, width: b.width * min(f, 1), height: b.height)), with: .color(Theme.fill))
        }
    }

    /// A button in the side panel: lit when chosen, like the rest of the app's.
    private func button(_ g: LiveGC, _ q: CGRect, _ text: String, on: Bool, size: CGFloat = 9) {
        if on { g.fill(Path(q), with: .color(Theme.text)) }
        else { g.pixelFrame(q, pixels: 1, with: .color(Theme.faint)) }
        g.draw(LiveText(fitText(text, size: size, width: q.width - 4), size: size, color: on ? Theme.inverse : Theme.text, bold: on && size > 9),
               at: CGPoint(x: q.midX, y: q.midY), anchor: .center)
    }

    private func draw(_ g: LiveGC, _ size: CGSize) {
        let r = CGRect(origin: .zero, size: size), ge = geo(r)
        // what's playing: the chord the five voices make
        let x0 = ge.main.minX
        // the voices' own inlets (left) and outlets (right), beside the faders: just their numbers
        for k in 0..<L.voices {
            let y = BoxLayout.fiveBraidsPortY(k)
            g.draw(LiveText("\(k + 1)", size: 8, color: Theme.comment), at: CGPoint(x: 0, y: y), anchor: .leading)
            g.draw(LiveText("\(k + 1)", size: 8, color: Theme.comment), at: CGPoint(x: r.maxX, y: y), anchor: .trailing)
        }
        let pw = x0 + textWidth("playing", size: 9)
        g.draw(LiveText("playing", size: 9, color: Theme.dim), at: CGPoint(x: x0, y: Self.headH / 2 - 3), anchor: .leading)
        g.draw(LiveText(Self.chordName(notes()), size: 13, color: Theme.text, bold: true),
               at: CGPoint(x: pw + 8, y: Self.headH / 2 - 3), anchor: .leading)
        let sel = selected, w = which
        for k in 0..<L.voices {
            // the voice number: the selected voice (its rows below the display) is lit
            button(g, ge.nums[k], "\(k + 1)", on: k == sel, size: 11)
            // its switch: on (lit) / off; an off voice's column is faded
            button(g, ge.ons[k], isOn(k) ? "on" : "off", on: isOn(k))
            g.dimmed(isOn(k) ? 1 : 0.35) { g in
                let i = L.base(k) + w
                vBar(g, ge.bars[k], CGFloat(spec.params[i].normalized(barValue(k, w))), held: grabbed == .main(k))
                g.draw(LiveText(fitText(label(k, w), size: 9, width: ge.vals[k].width), size: 9, color: Theme.text),
                       at: CGPoint(x: ge.vals[k].midX, y: ge.vals[k].midY + 1), anchor: .center)
                // taller: the voice's volume
                if k < ge.vols.count {
                    let li = L.base(k) + 4
                    vBar(g, ge.vols[k], CGFloat(spec.params[li].normalized(shown(li))), held: grabbed == .vol(k))
                    g.draw(LiveText("vol " + label(k, 4), size: 9, color: Theme.dim),
                           at: CGPoint(x: ge.volVals[k].midX, y: ge.volVals[k].midY + 1), anchor: .center)
                }
                // taller still: every setting of the voice; the one the faders play is lit
                if k < ge.rows.count {
                    for (s, q) in ge.rows[k].enumerated() {
                        let on = s == w, pi = L.base(k) + s
                        let name = ["env → timbre": "env→tmb", "harmonics": "harmon.", "lpg colour": "lpg col"][voiceParams[s]] ?? voiceParams[s]
                        let val = label(k, s)
                        let vw = textWidth(val, size: 8)
                        g.draw(LiveText(fitText(name, size: 8, width: max(q.width - vw - 4, 8)), size: 8, color: on ? Theme.text : Theme.dim, bold: on),
                               at: CGPoint(x: q.minX, y: q.minY + 5), anchor: .leading)
                        g.draw(LiveText(val, size: 8, color: on ? Theme.text : Theme.dim), at: CGPoint(x: q.maxX, y: q.minY + 5), anchor: .trailing)
                        hBar(g, CGRect(x: q.minX, y: q.minY + 11, width: q.width, height: 5),
                             CGFloat(spec.params[pi].normalized(barValue(k, s))), held: grabbed == .row(k, s) || on)
                    }
                }
            }
        }
        // wide: algorithms, chords, the keyboard
        if let p = ge.algoLabel {
            g.draw(LiveText(plaits ? "engine" : "algorithm", size: 9, color: Theme.dim), at: p, anchor: .leading)
            let a = clampIndex(shown(0), algos.count)
            for (k, q) in ge.algos.enumerated() { button(g, q, algos[k], on: k == a) }
        }
        if let p = ge.chordLabel {
            g.draw(LiveText("chords", size: 9, color: Theme.dim), at: p, anchor: .leading)
            let c = clampIndex(shown(7), L.chords.count + 1)
            for (k, q) in ge.chords.enumerated() { button(g, q, k == 0 ? "off" : L.chords[k - 1].name, on: k == c) }
        }
        if let kb = ge.keys { drawKeys(g, kb) }
        button(g, ge.editOne, "selected voice", on: !editsAll)
        button(g, ge.editAll, "all voices", on: editsAll)
    }

    // the keyboard: C1 … C6, the notes playing lit, the chord root marked
    private static let lowKey = 24, highKey = 84
    private static func isBlack(_ n: Int) -> Bool { [1, 3, 6, 8, 10].contains(((n % 12) + 12) % 12) }
    private static var whites: [Int] { (lowKey...highKey).filter { !isBlack($0) } }
    private func keyRects(_ kb: CGRect) -> [(n: Int, r: CGRect, black: Bool)] {
        let ws = Self.whites, ww = kb.width / CGFloat(ws.count)
        var out: [(Int, CGRect, Bool)] = ws.enumerated().map { ($1, CGRect(x: kb.minX + CGFloat($0) * ww, y: kb.minY, width: ww, height: kb.height), false) }
        for n in Self.lowKey...Self.highKey where Self.isBlack(n) {
            guard let i = ws.firstIndex(of: n - 1) else { continue }
            out.append((n, CGRect(x: kb.minX + CGFloat(i + 1) * ww - ww * 0.32, y: kb.minY, width: ww * 0.64, height: kb.height * 0.62), true))
        }
        return out
    }
    private func chordRootNote() -> Int {
        48 + clampIndex(shown(8), 12) + 12 * Int(shown(9).rounded())
    }
    private func drawKeys(_ g: LiveGC, _ kb: CGRect) {
        let playing = Set(notes()), root = chordRootNote()
        for k in keyRects(kb) {
            let lit = playing.contains(k.n)
            let fill = k.black ? (lit ? Theme.keyBlackLit : Theme.keyBlack) : (lit ? Theme.keyWhiteLit : Theme.keyWhite)
            // a black key covers what's under it first (its colour is see-through in the terminal skins)
            if k.black { g.fill(Path(k.r), with: .color(Theme.keyWhite)) }
            g.fill(Path(k.r), with: .color(fill))
            if !k.black { g.pixelFrame(k.r, pixels: 1, with: .color(Theme.keyGap)) }
            if k.n == root && !lit {
                g.fill(Path(CGRect(x: k.r.minX + 2, y: k.r.maxY - 5, width: k.r.width - 4, height: 3)), with: .color(Theme.dim))
            }
        }
    }

    /// Voice k's note from its settings alone (audio off): the scale, the chord and fine tune, no CV.
    private func stillNote(_ k: Int) -> Float {
        func at(_ i: Int) -> Float { value(i) }
        func idx(_ i: Int, _ n: Int) -> Int { min(max(Int(at(i).rounded()), 0), n - 1) }
        let b = L.base(k)
        return L.note(k, freq: at(b), root: idx(4, 12), scale: idx(5, L.scaleNames.count), chord: idx(7, L.chords.count + 1),
                      croot: idx(8, 12), coct: Int(at(9).rounded())) + (idx(7, L.chords.count + 1) == 0 ? at(b + 1) : 0)
            + 12 * (L.octIndex < spec.params.count ? at(L.octIndex).rounded() : 0)
    }

    /// The value of voice k's setting s, in words: the note for freq, the setting's own words otherwise.
    private func label(_ k: Int, _ s: Int) -> String {
        let i = L.base(k) + s, p = spec.params[i]
        let v = shown(i)
        switch s {
        case 0:
            let n = Int((live?.readouts[k] ?? stillNote(k)).rounded())
            return L.notes[((n % 12) + 12) % 12] + "\(n / 12 - 1)"
        case 5: return abs(v) < 0.02 ? "C" : (v < 0 ? "L" : "R") + "\(Int((abs(v) * 100).rounded()))"
        case 7: return v >= 4990 ? "drone" : p.display(v)
        case 9 where !plaits: return v >= 15.99 ? "off" : p.display(v)
        case 10 where !plaits: return v.rounded() <= 1 ? "off" : "÷\(Int(v.rounded()))"
        default: return p.display(v)
        }
    }

    /// The chord's name from the notes playing (as on a chord chart: Am7, C/G …).
    static func chordName(_ ns: [Int]) -> String {
        guard let bass = ns.min() else { return "—" }
        var pcs: [Int] = []
        for n in ns { let pc = ((n % 12) + 12) % 12; if !pcs.contains(pc) { pcs.append(pc) } }
        let b = ((bass % 12) + 12) % 12
        let order = [b] + pcs.filter { $0 != b }
        for r in order {
            for (name, iv) in FiveBraidsLayout.chords {
                let set = Set(([0] + iv).map { ($0 + r) % 12 })
                if set.count == pcs.count && pcs.allSatisfy(set.contains) {
                    let nice = name == "maj" ? "" : name == "min" ? "m" : name
                    return FiveBraidsLayout.notes[r] + nice + (r != b ? "/" + FiveBraidsLayout.notes[b] : "")
                }
            }
        }
        if pcs.count == 1 { return FiveBraidsLayout.notes[pcs[0]] }
        return pcs.map { FiveBraidsLayout.notes[$0] }.joined(separator: " ")
    }

    // MARK: pointer

    private enum Grab: Equatable { case main(Int), vol(Int), row(Int, Int) }
    private var grabbed: Grab?
    private var start: Float = 0
    private var grabbedKey: Int {
        switch grabbed { case .main(let k): return 1 + k; case .vol(let k): return 10 + k; case .row(let k, let s): return 100 + k * 20 + s; case nil: return 0 }
    }
    private func paramIndex(_ gr: Grab) -> Int {
        switch gr { case .main(let k): return L.base(k) + which; case .vol(let k): return L.base(k) + 4; case .row(let k, let s): return L.base(k) + s }
    }

    override func press(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) -> Bool {
        let ge = geo(r)
        func done() -> Bool { model.scheduleAutosave(); return true }
        if let k = ge.algos.firstIndex(where: { $0.contains(p) }) { setParam("algo", Float(k)); return done() }
        if let k = ge.chords.firstIndex(where: { $0.contains(p) }) { setParam("chord", Float(k)); return done() }
        if let kb = ge.keys, kb.contains(p) {
            // a key sets the chord's root (black keys first: they sit on top)
            let ks = keyRects(kb)
            if let k = ks.filter(\.black).first(where: { $0.r.contains(p) }) ?? ks.first(where: { !$0.black && $0.r.contains(p) }) {
                let root = ((k.n % 12) + 12) % 12
                setParam("croot", Float(root))
                setParam("coct", Float(min(max(Int(floor(Double(k.n - 48 - root) / 12)), -2), 2)))
            }
            return done()
        }
        if ge.editOne.contains(p) { setParam("all", 0); return done() }
        if ge.editAll.contains(p) { setParam("all", 1); return done() }
        if let k = ge.nums.firstIndex(where: { $0.contains(p) }) { setParam("sel", Float(k)); return done() }
        if let k = ge.ons.firstIndex(where: { $0.contains(p) }) { model.pressTrigger(id, L.trigIndex(k)); return true }
        var gr: Grab?
        if let k = ge.bars.firstIndex(where: { $0.contains(p) }) { gr = .main(k) }
        else if let k = ge.vols.firstIndex(where: { $0.contains(p) }) { gr = .vol(k) }
        else {
            for (k, rows) in ge.rows.enumerated() {
                if let s = rows.firstIndex(where: { $0.contains(p) }) {
                    // the name line picks what the big faders play; the bar under it sets the value
                    if p.y < rows[s].minY + 10 && !info.shift { setParam("faders", Float(s)); return done() }
                    gr = .row(k, s)
                }
            }
        }
        guard let gr else { return ge.cols.contains { $0.contains(p) } }
        let i = paramIndex(gr), ps = spec.params[i]
        if info.clickCount >= 2 { model.setParam(id, i, ps.def); grabbed = nil; return done() }
        grabbed = gr
        start = ps.normalized(value(i))
        if !info.shift { set(gr, p, r) }          // a press on a bar jumps there; ⇧: fine, from where it was
        return true
    }
    private func set(_ gr: Grab, _ p: CGPoint, _ r: CGRect) {
        let ge = geo(r), i = paramIndex(gr)
        let n: CGFloat
        switch gr {
        case .main(let k): let b = ge.bars[k]; n = (b.maxY - p.y) / b.height
        case .vol(let k): let b = ge.vols[k]; n = (b.maxY - p.y) / b.height
        case .row(let k, let s): let b = ge.rows[k][s]; n = (p.x - b.minX) / b.width
        }
        model.setParam(id, i, spec.params[i].value(fromNormalized: Float(min(max(n, 0), 1))))
    }
    override func drag(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) {
        guard let gr = grabbed else { return }
        if info.shift {
            let i = paramIndex(gr)
            let d: CGFloat
            if case .row = gr { d = p.x - info.start.x } else { d = info.start.y - p.y }
            model.setParam(id, i, spec.params[i].value(fromNormalized: min(max(start + Float(d) / 600, 0), 1)))
        } else {
            set(gr, p, r)
        }
    }
    override func release(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) {
        grabbed = nil
        model.scheduleAutosave()
    }
    override func help(_ p: CGPoint, _ r: CGRect) -> (String, String)? {
        (spec.name, "Each big bar is one voice's \(voiceParams[which]) — pick which setting with \"faders control\" "
         + "(or click a setting's name). Click a number to show that voice's rows. Drag a bar (⇧ for fine), double-click to reset. "
         + "Each voice's on / off switch sits at the foot of its column (on again plays it); inlets 1–5 bend each voice's pitch (an LFO for vibrato). "
         + "Stretch the box taller for volume faders and every setting of every voice, wider for the \(plaits ? "engines" : "algorithms"), chords and keyboard.")
    }
}
