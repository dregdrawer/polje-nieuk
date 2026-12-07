import SwiftUI
import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// Live displays drawn natively, the way Pure Data updates a canvas item.
//
// A live display (an LFO's curve, a meter, a playhead, a modulated row …) is a plain Core Animation layer
// on its box. A tick that changes it redraws just that layer: no SwiftUI update at all. Before this, every
// tick re-ran SwiftUI's update and layout for the whole box (~1 ms each), and a patch with a few dozen
// moving displays spent most of a core on that.
//
// The drawing code is shared with the SwiftUI path (used where native layers can't go: 3D mode, displays
// with SwiftUI drawn on top of them): it draws into `LiveGC`, which writes to either backend.

/// The drawing calls live displays use, on a Core Graphics context or a SwiftUI one.
struct LiveGC {
    enum Shading { case color(Color) }
    fileprivate let cg: CGContext?
    fileprivate let gc: GraphicsContext?
    init(cg: CGContext) { self.cg = cg; gc = nil }
    /// the Core Graphics context, when drawing natively
    var cgContext: CGContext? { cg }
    init(_ gc: GraphicsContext) { self.gc = gc; cg = nil }

    func fill(_ p: Path, with s: Shading, style: FillStyle = FillStyle()) {
        guard case .color(let col) = s else { return }
        if let gc { gc.fill(p, with: .color(col), style: style); return }
        guard let cg else { return }
        let fc = lineColour(col)        // zoomed out, every mark recedes (box backgrounds use fillSolid and stay solid)
        if Theme.code { Pixel.fill(cg, p.cgPath, fc, evenOdd: style.isEOFilled); return }
        cg.addPath(p.cgPath)
        cg.setFillColor(fc)
        cg.fillPath(using: style.isEOFilled ? .evenOdd : .winding)
    }

    /// Screen pixels per point of the drawing (zoom and display together): for thinning detail out when small.
    var pixelsPerPoint: CGFloat {
        guard let cg else { return 2 }
        let t = cg.userSpaceToDeviceSpaceTransform
        return max(hypot(t.a, t.b), 0.01)
    }

    /// A line's colour, fainter when zoomed out (by `calm`): lines, thin bars and grids recede with the zoom.
    func lineColour(_ c: Color) -> CGColor {
        let k = calm, base = LiveColor.cg(c)
        guard k < 0.999 else { return base }
        // fainter, and the colour drains out too (a red record light goes grey from afar)
        guard let comps = base.components, comps.count >= 4 else { return base.copy(alpha: base.alpha * k) ?? base }
        let grey = 0.2126 * comps[0] + 0.7152 * comps[1] + 0.0722 * comps[2]
        let d = min(max((1 - k) / 0.6, 0), 1)
        return CGColor(srgbRed: comps[0] + (grey - comps[0]) * d, green: comps[1] + (grey - comps[1]) * d,
                       blue: comps[2] + (grey - comps[2]) * d, alpha: comps[3] * k)
    }
    /// 1 at a normal size, down to 0.3 as the zoom shrinks the drawing: busy detail (waveforms, reels, outlines)
    /// is drawn this much fainter when zoomed out, so a far-off box reads calm.
    /// (eased off by the contrast past its middle: at full contrast nothing fades or greys)
    var calm: CGFloat { Self.calm(pixelsPerPoint) }
    /// Now always 1: zoomed out, everything keeps its full contrast (the fading was taken out).
    static func calm(_ ppp: CGFloat, floor: CGFloat = 0.3, from: CGFloat = 0.5, span: CGFloat = 1.0) -> CGFloat { 1 }

    /// The parts of a display that don't move (a background, grid lines, an LFO's curve): drawn once into an
    /// offscreen bitmap at the screen's resolution and stamped from then on, until `key` (whatever they're
    /// drawn from) or the zoom changes. Redrawing them on every frame was most of a busy patch's drawing.
    @MainActor func cached(_ key: AnyHashable, _ size: CGSize, _ body: (LiveGC) -> Void) {
        guard let cg, size.width >= 1, size.height >= 1 else { body(self); return }
        let t = cg.userSpaceToDeviceSpaceTransform
        let scale = max(hypot(t.a, t.b), 0.01)
        let k = DrawCache.Key(key: key, size: size, scale: (scale * 100).rounded(), look: DrawCache.look())
        if let layer = DrawCache.layers[k] {
            cg.draw(layer, in: CGRect(origin: .zero, size: size))
            return
        }
        let px = CGSize(width: (size.width * scale).rounded(.up), height: (size.height * scale).rounded(.up))
        guard let layer = CGLayer(cg, size: px, auxiliaryInfo: nil), let lc = layer.context else { body(self); return }
        // the layer runs y-up and the display y-down: drawn as is and stamped through the display's flip,
        // everything (text included) comes out the right way up
        lc.scaleBy(x: px.width / size.width, y: px.height / size.height)
        body(LiveGC(cg: lc))
        DrawCache.store(k, layer)
        cg.draw(layer, in: CGRect(origin: .zero, size: size))
    }

    /// Upright lines exactly one screen pixel wide (at least `minWidth` points), snapped to whole pixels: thin
    /// lines at a fractional zoom otherwise come out one or two pixels wide at random.
    func hairlines(_ xs: [CGFloat], from y0: CGFloat, to y1: CGFloat, minWidth: CGFloat = 1, with s: Shading) {
        guard case .color(let col) = s else { return }
        guard let cg else { fillRects(xs.map { CGRect(x: $0 - minWidth / 2, y: y0, width: minWidth, height: y1 - y0) }, with: s); return }
        let t = cg.userSpaceToDeviceSpaceTransform, inv = t.inverted()
        let px = max(hypot(t.a, t.b), 0.0001)
        let wDev = max((minWidth * px).rounded(), 1)
        let rects = xs.map { x -> CGRect in
            let d = CGPoint(x: x, y: 0).applying(t)
            let left = (d.x - wDev / 2).rounded()
            let a = CGPoint(x: left, y: d.y).applying(inv), b = CGPoint(x: left + wDev, y: d.y).applying(inv)
            return CGRect(x: min(a.x, b.x), y: y0, width: abs(b.x - a.x), height: y1 - y0)
        }
        cg.saveGState()
        cg.setShouldAntialias(false)
        cg.setFillColor(lineColour(col))
        cg.fill(rects)
        cg.restoreGState()
    }

    /// A frame round `r`, `thickness` screen pixels wide, drawn in screen pixels as one shape: its four sides
    /// meet exactly at the corners (sides drawn and rounded one by one overshot or fell short there).
    func pixelFrame(_ r: CGRect, pixels thickness: CGFloat, with s: Shading) {
        guard case .color(let col) = s else { return }
        guard let cg else { stroke(Path(r), with: s, lineWidth: thickness / 2); return }
        let t = cg.userSpaceToDeviceSpaceTransform
        let a = CGPoint(x: r.minX, y: r.minY).applying(t), b = CGPoint(x: r.maxX, y: r.maxY).applying(t)
        let x0 = min(a.x, b.x).rounded(), y0 = min(a.y, b.y).rounded(), x1 = max(a.x, b.x).rounded(), y1 = max(a.y, b.y).rounded()
        let w = max(thickness.rounded(), 1)
        guard x1 - x0 > 2 * w, y1 - y0 > 2 * w else { return }
        cg.saveGState()
        cg.concatenate(t.inverted())            // draw in screen pixels
        cg.setShouldAntialias(false)
        cg.setFillColor(lineColour(col))
        cg.fill([CGRect(x: x0, y: y0, width: x1 - x0, height: w), CGRect(x: x0, y: y1 - w, width: x1 - x0, height: w),
                 CGRect(x: x0, y: y0 + w, width: w, height: y1 - y0 - 2 * w), CGRect(x: x1 - w, y: y0 + w, width: w, height: y1 - y0 - 2 * w)])
        cg.restoreGState()
    }

    /// A rectangle with its edges on whole screen pixels (a marker that must look the same in every box).
    func pixelRect(_ r: CGRect, with s: Shading) {
        guard case .color(let col) = s else { return }
        guard let cg else { fillRects([r], with: s); return }
        let t = cg.userSpaceToDeviceSpaceTransform, inv = t.inverted()
        let a = CGPoint(x: r.minX, y: r.minY).applying(t), b = CGPoint(x: r.maxX, y: r.maxY).applying(t)
        let w = max((abs(b.x - a.x)).rounded(), 1), h = max((abs(b.y - a.y)).rounded(), 1)
        let x0 = min(a.x, b.x).rounded(), y0 = min(a.y, b.y).rounded()
        let p = CGPoint(x: x0, y: y0).applying(inv), q = CGPoint(x: x0 + w, y: y0 + h).applying(inv)
        cg.saveGState()
        cg.setShouldAntialias(false)
        cg.setFillColor(lineColour(col))
        cg.fill(CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y)))
        cg.restoreGState()
    }

    /// A note in a grid (terminal / hud): the cell filled, with a one-pixel break in the box's colour along its
    /// left and top edges — so notes side by side always show where one ends.
    func noteCell(_ r: CGRect, with s: Shading) {
        pixelRect(r, with: s)
        let px = 1 / pixelsPerPoint
        pixelRect(CGRect(x: r.minX - px, y: r.minY - px, width: px, height: r.height + px), with: .color(Theme.box))
        pixelRect(CGRect(x: r.minX - px, y: r.minY - px, width: r.width + px, height: px), with: .color(Theme.box))
    }

    /// A shape filled plainly in every skin (a box's background: the terminal skins' shading in bars would let
    /// the cables behind show through).
    func fillSolid(_ p: Path, with s: Shading) {
        guard case .color(let col) = s else { return }
        if let gc { gc.fill(p, with: .color(col)); return }
        guard let cg else { return }
        cg.addPath(p.cgPath)
        cg.setFillColor(LiveColor.cg(col))
        cg.fillPath()
    }

    /// A bitmap into `r` (the context runs y-down, so it's flipped back first). Natively only.
    func drawImage(_ img: CGImage, in r: CGRect, alpha: CGFloat = 1) {
        guard let cg else { return }
        cg.saveGState()
        if alpha < 0.999 { cg.setAlpha(alpha) }
        cg.translateBy(x: r.minX, y: r.maxY)
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .low
        cg.draw(img, in: CGRect(origin: .zero, size: r.size))
        cg.restoreGState()
    }

    /// Many small axis-aligned rectangles (waveform bars, grid lines): filled in one go without anti-aliasing —
    /// as a path of thousands of shapes they cost the drawing most of its time.
    func fillRects(_ rects: [CGRect], with s: Shading) {
        guard case .color(let col) = s, !rects.isEmpty else { return }
        if let gc {
            var p = Path()
            for r in rects { p.addRect(r) }
            gc.fill(p, with: .color(col))
            return
        }
        guard let cg else { return }
        cg.saveGState()
        cg.setShouldAntialias(false)
        cg.setFillColor(lineColour(col))
        cg.fill(Pixel.snap(rects, cg))
        cg.restoreGState()
    }

    func stroke(_ p: Path, with s: Shading, lineWidth: CGFloat = 1) {
        stroke(p, with: s, style: StrokeStyle(lineWidth: lineWidth))
    }

    func stroke(_ p: Path, with s: Shading, style: StrokeStyle) {
        guard case .color(let col) = s else { return }
        if let gc { gc.stroke(p, with: .color(col), style: style); return }
        guard let cg else { return }
        cg.saveGState()
        if Theme.code {
            // the terminal skin: thin, hard-cornered lines
            cg.addPath(p.cgPath)
            cg.setStrokeColor(lineColour(col))
            cg.setLineWidth(max(min(style.lineWidth, 1), 1 / pixelsPerPoint))
            cg.setLineCap(.butt)
            cg.setLineJoin(.miter)
            if !style.dash.isEmpty { cg.setLineDash(phase: style.dashPhase, lengths: style.dash) }
            cg.strokePath()
            cg.restoreGState()
            return
        }
        cg.addPath(p.cgPath)
        cg.setStrokeColor(lineColour(col))
        // never thinner than a screen pixel: zoomed out, hairlines blurred into grey (knobs, curves)
        cg.setLineWidth(max(style.lineWidth, 1 / pixelsPerPoint))
        cg.setLineCap(style.lineCap)
        cg.setLineJoin(style.lineJoin)
        if !style.dash.isEmpty { cg.setLineDash(phase: style.dashPhase, lengths: style.dash) }
        cg.strokePath()
        cg.restoreGState()
    }

    /// A stroke at exactly its width in every skin (the terminal skins thin other lines to 1 pt): a knob's lit arc.
    func strokeWide(_ p: Path, with s: Shading, lineWidth: CGFloat) {
        guard case .color(let col) = s else { return }
        if let gc { gc.stroke(p, with: .color(col), style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt)); return }
        guard let cg else { return }
        cg.saveGState()
        cg.addPath(p.cgPath)
        cg.setStrokeColor(lineColour(col))
        cg.setLineWidth(max(lineWidth, 1 / pixelsPerPoint))
        cg.setLineCap(.butt)
        cg.strokePath()
        cg.restoreGState()
    }

    /// Text, anchored like GraphicsContext.draw(_:at:anchor:).
    func draw(_ t: LiveText, at p: CGPoint, anchor: UnitPoint = .center) {
        if let gc {
            gc.draw(Text(Theme.code ? t.string.uppercased() : t.string).font(Theme.font(t.size, t.bold ? .semibold : .regular))
                        .foregroundColor(t.color), at: p, anchor: anchor)
            return
        }
        guard let cg, !t.string.isEmpty else { return }
        // too small to read (zoomed out): a faint line where the words are, instead of a speckle of letters
        if Theme.code && t.size * pixelsPerPoint < 5 {        // (code skins only: classic keeps its letters)
            let w = MainActor.assumeIsolated { textWidth(t.string, size: t.size) }, h = max(t.size * 0.3, 1 / pixelsPerPoint)
            let x = p.x - anchor.x * w, y = p.y - anchor.y * t.size + t.size * 0.35
            cg.saveGState()
            cg.setFillColor(LiveColor.cg(t.color.opacity(0.35)))
            cg.fill(CGRect(x: x, y: y, width: w, height: h))
            cg.restoreGState()
            return
        }
        // zoomed out the words recede too, more gently than the marks (they stay readable)
        let tk = Self.calm(pixelsPerPoint, floor: 0.35, from: 0.3, span: 0.9)
        let line = LiveColor.line(tk >= 0.999 ? t : LiveText(t.string, size: t.size, color: t.color.opacity(Double(tk)), bold: t.bold))
        var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
        let w = CGFloat(CTLineGetTypographicBounds(line, &asc, &desc, &lead))
        let h = asc + desc
        let x = p.x - anchor.x * w, top = p.y - anchor.y * h
        cg.saveGState()
        cg.textMatrix = CGAffineTransform(scaleX: 1, y: -1)        // the context runs y-down
        cg.textPosition = CGPoint(x: x, y: top + asc)
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    /// A left-to-right gradient across `rect` (stops: colour and 0…1 place), shown up to `upTo` of its width.
    func fillGradient(_ rect: CGRect, _ stops: [(Color, CGFloat)], upTo: CGFloat = 1) {
        let shown = CGRect(x: rect.minX, y: rect.minY, width: rect.width * min(max(upTo, 0), 1), height: rect.height)
        guard shown.width > 0 else { return }
        if let gc {
            let g = Gradient(stops: stops.map { .init(color: $0.0, location: $0.1) })
            gc.fill(Path(shown), with: .linearGradient(g, startPoint: CGPoint(x: rect.minX, y: rect.midY),
                                                       endPoint: CGPoint(x: rect.maxX, y: rect.midY)))
            return
        }
        guard let cg, let grad = CGGradient(colorsSpace: nil, colors: stops.map { LiveColor.cg($0.0) } as CFArray,
                                            locations: stops.map { $0.1 }) else { return }
        cg.saveGState()
        cg.clip(to: shown)
        cg.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY), options: [])
        cg.restoreGState()
    }

    /// Draw `body` clipped to `p` (GraphicsContext.drawLayer + clip).
    func clipped(to p: Path, _ body: (LiveGC) -> Void) {
        if let gc {
            gc.drawLayer { l in
                l.clip(to: p)
                body(LiveGC(l))
            }
            return
        }
        guard let cg else { return }
        cg.saveGState()
        cg.addPath(p.cgPath)
        cg.clip()
        body(self)
        cg.restoreGState()
    }
}

/// A cache key for a display's still parts: which display, which part, and the values they're drawn from.
struct StillKey: Hashable { let node: ObjectIdentifier; let part: Int; let values: [Float] }

/// Bitmaps of the still parts of displays (LiveGC.cached).
@MainActor enum DrawCache {
    struct Key: Hashable { let key: AnyHashable; let size: CGSize; let scale: CGFloat; let look: Int }
    static var layers: [Key: CGLayer] = [:]
    static func look() -> Int { CustomColours.version &* 4 &+ Theme.skin &* 2 &+ (Theme.light ? 1 : 0) }
    static func store(_ k: Key, _ l: CGLayer) {
        if layers.count > 400 { layers.removeAll() }       // zooming makes new sizes: start afresh now and then
        layers[k] = l
    }
}

/// The terminal skin's ASCII look for live displays: thin bars on whole pixels.
enum Pixel {
    /// one column (bar + gap), in box points
    static let column: CGFloat = 2
    /// A filled shape: rectangles stay solid; a small round dot becomes a square marker; anything else (a
    /// spectrum, a waveform, a reel) is drawn as thin vertical bars, the way a character screen shades an area.
    static func fill(_ cg: CGContext, _ p: CGPath, _ c: CGColor, evenOdd: Bool) {
        cg.saveGState()
        cg.setShouldAntialias(false)
        cg.setFillColor(c)
        let b = p.boundingBoxOfPath
        var rect = CGRect.zero
        if p.isRect(&rect) {
            cg.fill(snap([rect], cg))          // edges on whole pixels: thin bars all come out the same width
        } else if isRoundedRect(p) || b.width <= column * 1.5 || b.height < 1.5 {
            cg.addPath(p); cg.fillPath(using: evenOdd ? .evenOdd : .winding)
        } else {
            // any other shape (a reel, a waveform, a spectrum): a plain fill, smoothed
            cg.setShouldAntialias(true)
            cg.addPath(p); cg.fillPath(using: evenOdd ? .evenOdd : .winding)
        }
        cg.restoreGState()
    }
    /// Rectangles moved onto whole screen pixels, each side rounded and at least one pixel across — drawn
    /// without smoothing, thin bars otherwise came out one or two pixels wide depending on where they fell.
    static func snap(_ rects: [CGRect], _ cg: CGContext) -> [CGRect] {
        let t = cg.userSpaceToDeviceSpaceTransform, inv = t.inverted()
        return rects.map { r in
            let a = CGPoint(x: r.minX, y: r.minY).applying(t), b = CGPoint(x: r.maxX, y: r.maxY).applying(t)
            let x0 = min(a.x, b.x), y0 = min(a.y, b.y)
            let w = max(abs(b.x - a.x).rounded(), 1), h = max(abs(b.y - a.y).rounded(), 1)
            let p = CGPoint(x: x0.rounded(), y: y0.rounded()).applying(inv)
            let q = CGPoint(x: x0.rounded() + w, y: y0.rounded() + h).applying(inv)
            return CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y))
        }
    }

    /// A box, a button, a backdrop (Path(roundedRect:)): filled solid — shading it in bars let what's behind
    /// (cables) show through.
    private static func isRoundedRect(_ p: CGPath) -> Bool {
        var curves = 0, moves = 0, lines = 0
        p.applyWithBlock { e in
            switch e.pointee.type {
            case .addCurveToPoint, .addQuadCurveToPoint: curves += 1
            case .moveToPoint: moves += 1
            case .addLineToPoint: lines += 1
            default: break
            }
        }
        return moves == 1 && lines >= 3 && lines <= 8 && curves <= 24     // smooth (continuous) corners take several curves each
    }
    /// Value bars in character cells: ▮▮▮▯ — `fraction` of `r` filled, one cell every 3 points.
    static func cells(_ g: LiveGC, _ r: CGRect, _ fraction: CGFloat, _ on: Color, _ off: Color?) {
        let cell: CGFloat = 3
        let n = Int(r.width / cell), lit = Int((CGFloat(n) * min(max(fraction, 0), 1)).rounded())
        var a: [CGRect] = [], b: [CGRect] = []
        for k in 0..<max(n, 0) {
            let q = CGRect(x: r.minX + CGFloat(k) * cell, y: r.minY, width: cell - 1, height: r.height)
            if k < lit { a.append(q) } else { b.append(q) }
        }
        g.fillRects(a, with: .color(on))
        if let off { g.fillRects(b, with: .color(off)) }
    }
}

/// A line of monospaced text for a live display.
struct LiveText {
    let string: String
    let size: CGFloat
    let color: Color
    var bold = false
    init(_ string: String, size: CGFloat = 9, color: Color, bold: Bool = false) {
        self.string = string; self.size = size; self.color = color; self.bold = bold
    }
}

/// Colour and text conversions for the native path (cached: the same few colours and labels repeat).
/// Only ever used while drawing, on the main thread.
enum LiveColor {
    nonisolated(unsafe) private static var colors: [Color: CGColor] = [:]
    nonisolated(unsafe) private static var version = -1
    static func cg(_ c: Color) -> CGColor {
        // custom colours / light ↔ dark change what a Theme colour is: start the cache afresh then
        let v = MainActor.assumeIsolated { CustomColours.version &* 2 &+ (Theme.light ? 1 : 0) }
        if v != version { version = v; colors = [:]; lines = [:] }
        if let hit = colors[c] { return hit }
        // plain sRGB: a colour in its own (calibrated / extended) space made Core Graphics look up its
        // colour profile on every fill — a large part of drawing the live displays
        #if os(macOS)
        let ns = NSColor(c).usingColorSpace(.sRGB) ?? NSColor(c)
        let r = CGColor(srgbRed: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent, alpha: ns.alphaComponent)
        #else
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        let r = UIColor(c).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            ? CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) : UIColor(c).cgColor
        #endif
        if colors.count > 512 { colors = [:] }
        colors[c] = r
        return r
    }

    private struct LineKey: Hashable { let s: String; let size: CGFloat; let bold: Bool; let color: Color }
    nonisolated(unsafe) private static var lines: [LineKey: CTLine] = [:]
    static func line(_ t: LiveText) -> CTLine {
        let key = LineKey(s: t.string, size: t.size, bold: t.bold, color: t.color)
        let string = Theme.code ? t.string.uppercased() : t.string     // the terminal skin writes in capitals
        if let hit = lines[key] { return hit }
        let font = Theme.ctFont(t.size, bold: t.bold)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): cg(t.color),
        ]
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
        if lines.count > 2048 { lines = [:] }
        lines[key] = l
        return l
    }
}

/// One native live display: its layer, what it draws, and where it sits in its box.
@MainActor final class NativeLiveEntry: NSObject, ObservableObject, CALayerDelegate {
    let layer = CALayer()
    let slot = LiveSlot()
    var draw: ((LiveGC, CGSize) -> Void)?
    var boxID: UUID?
    /// where the display sits in its box (box points, unzoomed)
    var rect: CGRect = .zero {
        didSet { if rect != oldValue { NativeLive.place(self) } }
    }
    /// the zoom the layer is laid out at (its content is drawn scaled by this, so it stays sharp)
    var zoom: CGFloat = 1

    override init() {
        super.init()
        layer.delegate = self
        layer.isOpaque = false
        layer.masksToBounds = true
        layer.zPosition = 10
        layer.needsDisplayOnBoundsChange = true
        slot.onChange = { [weak self] in self?.changed() }
        slot.attach()
    }

    private var lastDraw: CFTimeInterval = 0
    /// A display changed: redraw it — unless it's off screen (then it waits until it's back), or the patch is
    /// zoomed out so far that it's small (then 10 fps is plenty: a zoomed-out patch full of LFOs, scopes and
    /// sequencers was most of the app's CPU).
    private func changed() {
        var root = layer
        while let s = root.superlayer { root = s }
        let onScreen = root !== layer && layer.convert(layer.bounds, to: root).intersects(root.bounds)
        let now = CACurrentMediaTime()
        guard onScreen else { slot.forget(); return }
        lastDraw = now
        layer.setNeedsDisplay()
    }

    func detach() {
        slot.active = false
        layer.removeFromSuperlayer()
    }
    func reattach() {
        slot.active = true
        NativeLive.place(self)
    }

    nonisolated func draw(_ layer: CALayer, in ctx: CGContext) {
        MainActor.assumeIsolated { self.render(ctx) }
    }
    private func render(_ ctx: CGContext) {
        guard let draw else { return }
        let s = layer.bounds.size
        guard s.width > 0, s.height > 0 else { return }
        if !layer.contentsAreFlipped() {
            ctx.translateBy(x: 0, y: s.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        let z = max(zoom, 0.01)
        ctx.scaleBy(x: z, y: z)
        draw(LiveGC(cg: ctx), CGSize(width: s.width / z, height: s.height / z))
    }
    nonisolated func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
}

@MainActor enum NativeLive {
    /// The coordinate space of a box's content (unzoomed), that displays report their place in.
    static let space = "liveBox"
    /// Set by the boxes' container: put / move an entry's layer on its box.
    static var place: (NativeLiveEntry) -> Void = { _ in }
}

private struct LiveBoxKey: EnvironmentKey { static let defaultValue: UUID? = nil }
private struct LiveOpacityKey: EnvironmentKey { static let defaultValue: Double = 1 }
extension EnvironmentValues {
    /// The box a display belongs to (set where boxes are hosted natively; nil elsewhere).
    var liveBox: UUID? {
        get { self[LiveBoxKey.self] }
        set { self[LiveBoxKey.self] = newValue }
    }
    /// The box's dimming (bypassed boxes are drawn at 35 %): native layers apply it themselves.
    var liveOpacity: Double {
        get { self[LiveOpacityKey.self] }
        set { self[LiveOpacityKey.self] = newValue }
    }
}

/// Where a box can be grabbed to move it (its title, the empty port-row space, free text), reported in
/// the box's own coordinates whenever its layout changes. The canvas moves boxes from these places itself,
/// straight from the mouse / touch events — SwiftUI's gesture handling put a dragged box a frame or more
/// behind the pointer.
struct DragZone: View {
    let model: AppModel
    let id: UUID
    let key: Int
    /// keep clear of the edges, where the ports are (dragging from a port makes a cable)
    var inset: CGFloat = 0
    @Environment(\.liveBox) private var box
    var body: some View {
        if box != nil {
            Color.clear
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(NativeLive.space)) } action: { r in
                    model.dragZones[id, default: [:]][key] = r.insetBy(dx: min(inset, r.width / 2), dy: 0)
                }
                .onDisappear { model.dragZones[id]?[key] = nil }
        }
    }
}

/// A line of live text outside the canvas (the top bar), drawn natively in its own layer: an update redraws
/// just that layer, with no SwiftUI update of the window around it.
struct BarLiveText: View {
    let width: CGFloat
    let signature: () -> Int
    let text: () -> (String, Color)
    var body: some View {
        Platform(signature: signature, text: text)
            .frame(width: width, height: 14)
    }

    @MainActor final class Box: NSObject, CALayerDelegate {
        let layer = CALayer()
        let slot = LiveSlot()
        var text: (() -> (String, Color))?
        override init() {
            super.init()
            layer.delegate = self
            layer.isOpaque = false
            slot.onChange = { [weak self] in self?.layer.setNeedsDisplay() }
            slot.every = 3
            slot.attach()
        }
        nonisolated func draw(_ layer: CALayer, in ctx: CGContext) {
            MainActor.assumeIsolated {
                guard let text else { return }
                let s = layer.bounds.size
                if !layer.contentsAreFlipped() { ctx.translateBy(x: 0, y: s.height); ctx.scaleBy(x: 1, y: -1) }
                let (t, c) = text()
                LiveGC(cg: ctx).draw(LiveText(t, size: 10, color: c), at: CGPoint(x: 0, y: s.height / 2), anchor: .leading)
            }
        }
        nonisolated func action(for layer: CALayer, forKey event: String) -> CAAction? { NSNull() }
    }

    #if os(macOS)
    struct Platform: NSViewRepresentable {
        let signature: () -> Int
        let text: () -> (String, Color)
        func makeCoordinator() -> Box { Box() }
        func makeNSView(context: Context) -> NSView {
            let v = LayerView(); v.wantsLayer = true
            v.layer?.addSublayer(context.coordinator.layer)
            v.box = context.coordinator
            return v
        }
        func updateNSView(_ v: NSView, context: Context) {
            context.coordinator.text = text
            context.coordinator.slot.signature = signature
            context.coordinator.layer.contentsScale = v.window?.backingScaleFactor ?? 2
            context.coordinator.layer.setNeedsDisplay()
        }
    }
    final class LayerView: NSView {
        weak var box: Box?
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            box?.layer.frame = bounds
            CATransaction.commit()
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    #else
    struct Platform: UIViewRepresentable {
        let signature: () -> Int
        let text: () -> (String, Color)
        func makeCoordinator() -> Box { Box() }
        func makeUIView(context: Context) -> UIView {
            let v = LayerView(); v.isUserInteractionEnabled = false
            v.layer.addSublayer(context.coordinator.layer)
            v.box = context.coordinator
            return v
        }
        func updateUIView(_ v: UIView, context: Context) {
            context.coordinator.text = text
            context.coordinator.slot.signature = signature
            context.coordinator.layer.contentsScale = v.window?.screen.scale ?? 2
            context.coordinator.layer.setNeedsDisplay()
        }
    }
    final class LayerView: UIView {
        weak var box: Box?
        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            box?.layer.frame = bounds
            CATransaction.commit()
        }
    }
    #endif
}
