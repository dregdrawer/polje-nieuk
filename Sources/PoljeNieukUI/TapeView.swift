import SwiftUI
import QuartzCore
import PoljeNieukCore

/// tape: two reels that turn with the tape (its speed, direction, wow and flutter), their packs growing and
/// shrinking as it winds across, the tape running past a guide, the head and the capstan, a VU needle,
/// and the position bar (click or drag to move the tape).
@MainActor enum TapeReels {
    struct State { var a = 0.0, b = 0.0, c = 0.0, t: CFTimeInterval = 0, vu = 0.0 }
    static var state: [UUID: State] = [:]
}

final class TapeDisplay: NativeDisplay {
    private func deck(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: r.minY + 2, width: r.width, height: r.height - 2 - 22) }
    private func strip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: r.maxY - 20, width: r.width, height: 18) }
    private static let label: CGFloat = 46
    private func track(_ r: CGRect) -> CGRect { let s = strip(r); return CGRect(x: s.minX + Self.label, y: s.minY, width: s.width - 2 * Self.label, height: s.height) }

    override func parts(_ r: CGRect) -> [LivePart] {
        guard let d = dsp else { return [] }
        let nid = id
        let reels = part("tape", deck(r), smooth: true, signature: {
            let v = d.readouts[TapeLayout.speedSlot], lv = d.readouts[TapeLayout.levelSlot], st = d.readouts[TapeLayout.stateSlot]
            // moving (or the needle still falling, or the REC light blinking): every frame; still: one picture
            if abs(v) > 0.0002 || lv > 0.0005 || st > 1.5 { return Int(CACurrentMediaTime() * 240) }
            return LiveSig.q(d.readouts[TapeLayout.posSlot], 20) &+ LiveSig.q(d.readouts[TapeLayout.lengthSlot], 20) &* 7 &+ Int(st) &* 131
                &+ Int(d.readouts[TapeLayout.loopSlot]) &* 977
        }) { [spec] g, size in
            TapeDisplay.drawDeck(g, size, d, nid)
            // the ports down the sides (2 points: the deck starts that far into the display)
            for (i, name) in spec.inputs.enumerated() {
                g.draw(LiveText(name, size: 8, color: Theme.dim), at: CGPoint(x: 0, y: BoxLayout.tapePortY(i) - 2), anchor: .leading)
            }
            for (i, name) in spec.outputs.enumerated() {
                g.draw(LiveText(name, size: 8, color: Theme.dim), at: CGPoint(x: size.width, y: BoxLayout.tapePortY(i) - 2), anchor: .trailing)
            }
        }
        let bar = part("tapebar", strip(r), signature: {
            LiveSig.q(d.readouts[TapeLayout.posSlot], 200) &+ LiveSig.q(d.readouts[TapeLayout.lengthSlot], 20) &* 7
                &+ Int(d.readouts[TapeLayout.beatsSlot]) &* 31 &+ Int(d.readouts[TapeLayout.loopSlot]) &* 977
        }) { g, size in TapeDisplay.drawStrip(g, size, d) }
        return [reels, bar]
    }

    private static func time(_ s: Double) -> String {
        let t = max(s, 0)
        return String(format: "%d:%04.1f", Int(t / 60), t.truncatingRemainder(dividingBy: 60))
    }

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)) }

    /// Where a line from `p` touches the circle (c, r) — the lower of the two tangent points.
    private static func tangent(from p: CGPoint, _ c: CGPoint, _ r: CGFloat) -> CGPoint {
        let dx = p.x - c.x, dy = p.y - c.y, d = max(hypot(dx, dy), r + 0.01)
        let th = atan2(dy, dx), ph = acos(r / d)
        let a = CGPoint(x: c.x + r * cos(th + ph), y: c.y + r * sin(th + ph))
        let b = CGPoint(x: c.x + r * cos(th - ph), y: c.y + r * sin(th - ph))
        return a.y > b.y ? a : b
    }

    static func drawDeck(_ g: LiveGC, _ size: CGSize, _ d: DSPNode, _ id: UUID) {
        if d.readouts[TapeLayout.loopSlot] > 0.5 { drawLoop(g, size, d, id); return }
        let w = size.width, h = size.height
        let pos = Double(d.readouts[TapeLayout.posSlot]), len = Double(d.readouts[TapeLayout.lengthSlot])
        let v = Double(d.readouts[TapeLayout.speedSlot]), st = Int(d.readouts[TapeLayout.stateSlot])
        let level = Double(d.readouts[TapeLayout.levelSlot])
        var s = TapeReels.state[id] ?? .init()
        let now = CACurrentMediaTime()
        let dt = s.t == 0 ? 0 : min(now - s.t, 0.1)
        s.t = now

        let R = max(min(h * 0.38, w * 0.17), 8)
        let hub = R * 0.27, full = R * 0.93
        let cy = h * 0.42
        let c1 = CGPoint(x: w * 0.28, y: cy), c2 = CGPoint(x: w * 0.72, y: cy)
        // how much tape is on each reel: the whole reel holds a bit more than what's on it (at least a minute)
        let reel = max(len * 1.15, 60)
        let f = min(max(pos / reel, 0), 1)
        let r1 = CGFloat((Double(hub * hub) + (1 - f) * Double(full * full - hub * hub)).squareRoot())
        let r2 = CGFloat((Double(hub * hub) + f * Double(full * full - hub * hub)).squareRoot())
        // the tape moves 70 points a second at 1×: each reel turns as fast as its pack's size allows
        let lin = 70 * v * dt
        s.a += lin / Double(r1); s.b += lin / Double(r2); s.c += lin / 4.5
        s.vu += (min(level, 1.6) - s.vu) * min(dt * 10, 1)
        TapeReels.state[id] = s

        // the tape path: left pack → guide → head → capstan → right pack
        let baseY = h - 9
        let guide = CGPoint(x: w * 0.38, y: baseY), head = CGPoint(x: w * 0.5, y: baseY), cap = CGPoint(x: w * 0.62, y: baseY)
        var tape = Path()
        tape.move(to: tangent(from: guide, c1, r1))
        tape.addLine(to: guide); tape.addLine(to: head); tape.addLine(to: cap)
        tape.addLine(to: tangent(from: cap, c2, r2))
        g.stroke(tape, with: .color(Theme.dim), lineWidth: 1.6)

        for (c, rp, ang) in [(c1, r1, s.a), (c2, r2, s.b)] {
            let a = -ang                                    // forward: both reels turn anticlockwise
            g.fill(circle(c, R), with: .color(Theme.row))
            g.fill(circle(c, rp), with: .color(Theme.fill))
            g.stroke(circle(c, rp - 0.5), with: .color(Theme.dim), lineWidth: 1)
            g.stroke(circle(c, R), with: .color(Theme.border), lineWidth: 1.2)
            // the flange's three windows, turning
            for k in 0..<3 {
                let t = a + Double(k) * 2 * .pi / 3
                let wc = CGPoint(x: c.x + R * 0.6 * CGFloat(cos(t)), y: c.y + R * 0.6 * CGFloat(sin(t)))
                g.stroke(circle(wc, R * 0.25), with: .color(Theme.dim.opacity(0.85)), lineWidth: 1)
            }
            g.fill(circle(c, hub), with: .color(Theme.box))
            g.stroke(circle(c, hub), with: .color(Theme.dim), lineWidth: 1)
            var teeth = Path()
            for k in 0..<3 {
                let t = a + Double(k) * 2 * .pi / 3 + .pi / 3
                teeth.move(to: CGPoint(x: c.x + hub * 0.35 * CGFloat(cos(t)), y: c.y + hub * 0.35 * CGFloat(sin(t))))
                teeth.addLine(to: CGPoint(x: c.x + hub * 0.9 * CGFloat(cos(t)), y: c.y + hub * 0.9 * CGFloat(sin(t))))
            }
            g.stroke(teeth, with: .color(Theme.dim), lineWidth: 1.6)
        }
        // guide, head, capstan and pinch roller
        g.fill(circle(guide, 3), with: .color(Theme.fill))
        g.fill(Path(roundedRect: CGRect(x: head.x - 8, y: head.y - 1, width: 16, height: 8), cornerRadius: Theme.code ? 0 : 2),
               with: .color(st == 2 ? Theme.rec : Theme.dim))
        g.fill(circle(cap, 2.5), with: .color(Theme.text))
        let roller = CGPoint(x: cap.x, y: cap.y + 5.5)
        g.stroke(circle(roller, 4.5), with: .color(Theme.dim), lineWidth: 1)
        var mark = Path()
        mark.move(to: roller)
        mark.addLine(to: CGPoint(x: roller.x + 4 * CGFloat(cos(s.c)), y: roller.y + 4 * CGFloat(sin(s.c))))
        g.stroke(mark, with: .color(Theme.dim), lineWidth: 1)

        // VU needle between the reels
        let vr = max(min((c2.x - c1.x - 2 * R) / 2 - 2, R * 0.45), 7), vc = CGPoint(x: w * 0.5, y: cy + vr * 0.4)
        let db = 20 * log10(max(s.vu, 1e-4))
        let frac = min(max((db + 30) / 33, 0), 1)          // −30 … +3 dB
        let a0 = Double.pi * 1.2, a1 = Double.pi * 1.8
        var arc = Path(); arc.addArc(center: vc, radius: vr, startAngle: .radians(a0), endAngle: .radians(a0 + (a1 - a0) * 0.9), clockwise: false)
        g.stroke(arc, with: .color(Theme.faint), lineWidth: 1.5)
        var red = Path(); red.addArc(center: vc, radius: vr, startAngle: .radians(a0 + (a1 - a0) * 0.9), endAngle: .radians(a1), clockwise: false)
        g.stroke(red, with: .color(Theme.rec.opacity(0.8)), lineWidth: 1.5)
        let na = a0 + (a1 - a0) * frac
        var needle = Path()
        needle.move(to: vc)
        needle.addLine(to: CGPoint(x: vc.x + (vr + 2) * CGFloat(cos(na)), y: vc.y + (vr + 2) * CGFloat(sin(na))))
        g.stroke(needle, with: .color(Theme.text), lineWidth: 1)
        g.draw(LiveText(String(format: "%.2f×", v), size: 8, color: abs(v) > 0.001 ? Theme.text : Theme.dim), at: CGPoint(x: vc.x, y: vc.y + 8))
        if st == 2 && Int(now * 2.5) % 2 == 0 {
            g.fill(circle(CGPoint(x: 8, y: 8), 3.5), with: .color(Theme.rec))
        }
    }

    /// Tape loop: a spliced loop of tape round two rollers, past the head; the splice and the marks on the tape go
    /// round with it, so the splice passes the head just as the loop starts again.
    static func drawLoop(_ g: LiveGC, _ size: CGSize, _ d: DSPNode, _ id: UUID) {
        let w = size.width, h = size.height
        let pos = Double(d.readouts[TapeLayout.posSlot]), len = max(Double(d.readouts[TapeLayout.lengthSlot]), 0.01)
        let v = Double(d.readouts[TapeLayout.speedSlot]), st = Int(d.readouts[TapeLayout.stateSlot])
        let level = Double(d.readouts[TapeLayout.levelSlot])
        var s = TapeReels.state[id] ?? .init()
        let now = CACurrentMediaTime()
        let dt = s.t == 0 ? 0 : min(now - s.t, 0.1)
        s.t = now
        let cy = h * 0.42
        let rr = max(min(h * 0.32, w * 0.13), 6)
        let c1 = CGPoint(x: w * 0.25, y: cy), c2 = CGPoint(x: w * 0.75, y: cy)
        let D = Double(c2.x - c1.x), R = Double(rr) + 1.5            // the tape runs just outside the rollers
        let P = 2 * D + 2 * Double.pi * R
        func point(_ s0: Double) -> CGPoint {
            var t = s0.truncatingRemainder(dividingBy: P); if t < 0 { t += P }
            if t < D { return CGPoint(x: c1.x + CGFloat(t), y: cy + CGFloat(R)) }
            t -= D
            if t < Double.pi * R { let a = Double.pi / 2 - t / R; return CGPoint(x: c2.x + CGFloat(R * cos(a)), y: cy + CGFloat(R * sin(a))) }
            t -= Double.pi * R
            if t < D { return CGPoint(x: c2.x - CGFloat(t), y: cy - CGFloat(R)) }
            t -= D
            let a = -Double.pi / 2 - t / R
            return CGPoint(x: c1.x + CGFloat(R * cos(a)), y: cy + CGFloat(R * sin(a)))
        }
        // the rollers turn as fast as the tape: once round the loop per loop length
        s.a += P / len * v * dt / R
        s.vu += (min(level, 1.6) - s.vu) * min(dt * 10, 1)
        TapeReels.state[id] = s

        // the tape: the head sits under it at the middle; the splice passed the head `pos` ago
        var loop = Path()
        loop.move(to: point(0))
        for k in 1...96 { loop.addLine(to: point(P * Double(k) / 96)) }
        g.stroke(loop, with: .color(Theme.dim), lineWidth: 1.6)
        let head = CGPoint(x: w * 0.5, y: cy + CGFloat(R))
        let sHead = Double(head.x - c1.x)
        var frac = (pos / len).truncatingRemainder(dividingBy: 1); if frac < 0 { frac += 1 }
        let splice = sHead - frac * P
        for k in 1..<12 {
            let p = point(splice + P * Double(k) / 12)
            g.fill(circle(p, 1.1), with: .color(Theme.faint))
        }
        var sp = Path()
        sp.move(to: point(splice - 3)); sp.addLine(to: point(splice)); sp.addLine(to: point(splice + 3))
        g.stroke(sp, with: .color(Theme.text), lineWidth: 3)
        for c in [c1, c2] {
            g.fill(circle(c, rr), with: .color(Theme.row))
            g.stroke(circle(c, rr), with: .color(Theme.border), lineWidth: 1.2)
            var spokes = Path()
            for k in 0..<3 {
                let t = -s.a + Double(k) * 2 * .pi / 3
                spokes.move(to: CGPoint(x: c.x + rr * 0.25 * CGFloat(cos(t)), y: c.y + rr * 0.25 * CGFloat(sin(t))))
                spokes.addLine(to: CGPoint(x: c.x + rr * 0.85 * CGFloat(cos(t)), y: c.y + rr * 0.85 * CGFloat(sin(t))))
            }
            g.stroke(spokes, with: .color(Theme.dim), lineWidth: 1.4)
            g.fill(circle(c, rr * 0.18), with: .color(Theme.dim))
        }
        // head, capstan and pinch roller under the tape
        g.fill(Path(roundedRect: CGRect(x: head.x - 8, y: head.y + 1, width: 16, height: 7), cornerRadius: Theme.code ? 0 : 2),
               with: .color(st == 2 ? Theme.rec : Theme.fill))
        let cap = CGPoint(x: w * 0.62, y: cy + CGFloat(R) + 3)
        g.fill(circle(cap, 2.5), with: .color(Theme.text))
        g.stroke(circle(CGPoint(x: cap.x, y: cap.y + 3.5), 3.5), with: .color(Theme.dim), lineWidth: 1)
        // VU needle and speed inside the loop
        let vr = max(min(CGFloat(D) / 2 - rr - 6, rr * 0.7), 7), vc = CGPoint(x: w * 0.5, y: cy + vr * 0.3)
        let db = 20 * log10(max(s.vu, 1e-4))
        let fr = min(max((db + 30) / 33, 0), 1)
        let a0 = Double.pi * 1.2, a1 = Double.pi * 1.8
        var arc = Path(); arc.addArc(center: vc, radius: vr, startAngle: .radians(a0), endAngle: .radians(a0 + (a1 - a0) * 0.9), clockwise: false)
        g.stroke(arc, with: .color(Theme.faint), lineWidth: 1.5)
        var red = Path(); red.addArc(center: vc, radius: vr, startAngle: .radians(a0 + (a1 - a0) * 0.9), endAngle: .radians(a1), clockwise: false)
        g.stroke(red, with: .color(Theme.rec.opacity(0.8)), lineWidth: 1.5)
        let na = a0 + (a1 - a0) * fr
        var needle = Path()
        needle.move(to: vc)
        needle.addLine(to: CGPoint(x: vc.x + (vr + 2) * CGFloat(cos(na)), y: vc.y + (vr + 2) * CGFloat(sin(na))))
        g.stroke(needle, with: .color(Theme.text), lineWidth: 1)
        g.draw(LiveText(String(format: "%.2f×", v), size: 8, color: abs(v) > 0.001 ? Theme.text : Theme.dim), at: CGPoint(x: vc.x, y: vc.y + 8))
        if st == 2 && Int(now * 2.5) % 2 == 0 { g.fill(circle(CGPoint(x: w - 8, y: 8), 3.5), with: .color(Theme.rec)) }
    }

    /// "1 bar", "4 bars", "2 beats" (a clocked loop's length).
    static func beatsLabel(_ b: Float) -> String {
        if b >= 4 { let bars = Int(b / 4); return bars == 1 ? "1 bar" : "\(bars) bars" }
        return b == 1 ? "1 beat" : "\(Int(b)) beats"
    }

    static func drawStrip(_ g: LiveGC, _ size: CGSize, _ d: DSPNode) {
        let pos = Double(d.readouts[TapeLayout.posSlot]), len = Double(d.readouts[TapeLayout.lengthSlot])
        let st = Int(d.readouts[TapeLayout.stateSlot])
        let midY = size.height / 2
        if len <= 0 && st != 2 && d.readouts[TapeLayout.loopSlot] < 0.5 {
            g.draw(LiveText("drop an audio file here or press REC", size: 8, color: Theme.dim), at: CGPoint(x: size.width / 2, y: midY))
            return
        }
        g.draw(LiveText(time(pos), size: 9, color: Theme.text), at: CGPoint(x: 4, y: midY), anchor: .leading)
        let beats = d.readouts[TapeLayout.beatsSlot]
        g.draw(LiveText(beats > 0 ? beatsLabel(beats) : time(len), size: 9, color: Theme.dim), at: CGPoint(x: size.width - 4, y: midY), anchor: .trailing)
        let bar = CGRect(x: label, y: midY - 3, width: size.width - 2 * label, height: 6)
        g.fill(Path(roundedRect: bar, cornerRadius: Theme.code ? 0 : 3), with: .color(Theme.row))
        let f = len > 0 ? CGFloat(min(max(pos / len, 0), 1)) : 0
        g.fill(Path(roundedRect: CGRect(x: bar.minX, y: bar.minY, width: bar.width * f, height: bar.height), cornerRadius: Theme.code ? 0 : 3),
               with: .color(st == 2 ? Theme.rec.opacity(0.7) : Theme.fill))
        g.fill(Path(CGRect(x: bar.minX + bar.width * f - 0.75, y: bar.minY - 3, width: 1.5, height: bar.height + 6)), with: .color(Theme.text))
    }

    // MARK: moving the tape

    private func seek(_ p: CGPoint, _ r: CGRect) {
        guard let d = dsp, let t = d as? TapeTransport else { return }
        let len = Double(d.readouts[TapeLayout.lengthSlot])
        guard len > 0 else { return }
        let tr = track(r)
        t.seekRequest = Double(min(max((p.x - tr.minX) / max(tr.width, 1), 0), 1)) * len
    }
    // a hand on the deck: hold to brake the tape to a stop, drag sideways to move it yourself (forwards or
    // backwards, as fast as you move), let go and the motor takes over again; double-click: play / stop
    private var onDeck = false
    private var last: (x: CGFloat, t: CFTimeInterval) = (0, 0)
    private var handSpeed: Double = 0

    override func press(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) -> Bool {
        if track(r).insetBy(dx: -4, dy: 0).contains(p) { onDeck = false; seek(p, r); return true }
        guard deck(r).contains(p), let t = dsp as? TapeTransport else { return false }
        onDeck = true
        last = (p.x, CACurrentMediaTime()); handSpeed = 0
        t.handMode = 1
        return true
    }
    override func drag(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) {
        guard onDeck else { seek(p, r); return }
        guard let t = dsp as? TapeTransport, info.moved else { return }
        let now = CACurrentMediaTime(), dt = max(now - last.t, 0.004)
        // the tape moves 70 points a second at 1× (as drawn): the hand's speed in those terms, a little smoothed
        let v = Double(p.x - last.x) / dt / 70
        handSpeed += (v - handSpeed) * min(dt / 0.04, 1)
        last = (p.x, now)
        t.scrubSpeed = handSpeed
        t.scrubSerial &+= 1
        t.handMode = 2
    }
    override func release(_ p: CGPoint, _ r: CGRect, _ info: PointerInfo) {
        guard onDeck else { return }
        onDeck = false
        (dsp as? TapeTransport)?.handMode = 0
        if !info.moved && info.clickCount == 2, let d = dsp {
            model.fire(id, d.readouts[TapeLayout.stateSlot] >= 1 ? TapeLayout.stop : TapeLayout.play)
        }
    }

    override func help(_ p: CGPoint, _ r: CGRect) -> (String, String)? {
        if strip(r).contains(p) { return ("position", "Where the tape is, and how long what's on it lasts. Click or drag along the bar to move the tape there.") }
        if deck(r).contains(p) {
            return ("tape", "The tape: the reels turn with its speed and direction — wow and flutter too — and it winds from the left reel to the right (in loop mode it goes round two rollers, and the splice passes the head as the loop starts again). Hold it to brake it to a stop with your hand, drag sideways to move it yourself, forwards or backwards; let go and the motor takes over. Double-click: play / stop. The needle is the output level. Drop an audio file on the box (or a recording from rec) to put it on the tape.")
        }
        return nil
    }
}

/// selftest --tape-png: the deck drawn to a picture (checks the drawing without the app).
public enum TapePreview {
    @MainActor public static func png(_ d: DSPNode, width: Int, height: Int, to url: URL) {
        let scale = 2
        guard let ctx = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(gray: 0.055, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: width * scale, height: height * scale))
        ctx.translateBy(x: 0, y: CGFloat(height * scale)); ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        let g = LiveGC(cg: ctx)
        let id = UUID()
        for _ in 0..<3 { TapeDisplay.drawDeck(g, CGSize(width: width, height: height - 22), d, id); usleep(20_000) }
        ctx.translateBy(x: 0, y: CGFloat(height - 20))
        TapeDisplay.drawStrip(g, CGSize(width: width, height: 18), d)
        guard let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
    }
}
