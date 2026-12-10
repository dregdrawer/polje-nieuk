import SwiftUI
import CoreText
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import PoljeNieukCore

/// Black & white (or white & black in the light scheme). Colour only for meters and recording.
enum Theme {
    /// Light scheme on/off (persisted by AppModel). Every colour below follows it.
    nonisolated(unsafe) static var light = UserDefaults.standard.bool(forKey: "lightScheme")

    /// The skin (view ▸ Skin, remembered): 0 classic, 1 terminal (a code editor: no frames, syntax colours).
    nonisolated(unsafe) static var skin = UserDefaults.standard.object(forKey: "skin") == nil ? 1 : UserDefaults.standard.integer(forKey: "skin")   // terminal by default
    /// terminal or hud: the skins drawn in the pixel font, in capitals, with ASCII displays
    static var code: Bool { skin == 1 || skin == 2 }
    static let skinNames = ["classic", "terminal", "hud"]
    /// box corners: square in the terminal skin
    static var radius: CGFloat { skin == 2 ? 4 : (code ? 0 : 3) }
    /// hud: boxes outlined like the readout panels on a scope screen
    static var outlined: Bool { skin == 2 }
    /// terminal: boxes are text-mode windows — a line frame with the title set into its top edge
    static var textMode: Bool { skin == 1 }

    /// The terminal skin's colours (a dark and a light editor theme).
    struct TermPalette {
        let bg, grid, box, row, fill, border, faint, text, dim, cable, bar, selected: Color
        let keyword, function, variable, number, string, comment, type: Color
    }
    /// A colour as 0xRRGGBB (sRGB).
    static func rgbValue(_ c: Color) -> UInt32 {
        #if os(macOS)
        let n = NSColor(c).usingColorSpace(.sRGB) ?? NSColor(c)
        let r = n.redComponent, g = n.greenComponent, b = n.blueComponent
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a)
        #endif
        func byte(_ x: CGFloat) -> UInt32 { UInt32(min(max(x, 0), 1) * 255 + 0.5) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }
    static func rgb(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, opacity: a)
    }
    // terminal: a text-mode screen (htop, an old file manager) — white and greys on black, or ink on paper
    static let termDark = TermPalette(bg: rgb(0x000000), grid: .clear, box: rgb(0x000000), row: rgb(0x000000),
                                      fill: rgb(0x5A5A5A), border: rgb(0x6E6E6E), faint: rgb(0x3A3A3A), text: rgb(0xE6E6E6),
                                      dim: rgb(0x8E8E8E), cable: rgb(0x9A9A9A), bar: rgb(0x000000), selected: rgb(0xFFFFFF),
                                      keyword: rgb(0xFFFFFF), function: rgb(0xFFFFFF), variable: rgb(0xAAAAAA), number: rgb(0xE6E6E6),
                                      string: rgb(0xE6E6E6), comment: rgb(0x6E6E6E), type: rgb(0xFFFFFF))
    static let termLight = TermPalette(bg: rgb(0xF3F2EC), grid: .clear, box: rgb(0xF3F2EC), row: rgb(0xF3F2EC),
                                       fill: rgb(0xCBCBC5), border: rgb(0x8A8A85), faint: rgb(0xC4C4BE), text: rgb(0x151515),
                                       dim: rgb(0x606060), cable: rgb(0x555555), bar: rgb(0xF3F2EC), selected: rgb(0x000000),
                                       keyword: rgb(0x000000), function: rgb(0x000000), variable: rgb(0x4A4A4A), number: rgb(0x151515),
                                       string: rgb(0x151515), comment: rgb(0x8A8A85), type: rgb(0x000000))
    /// hud: a phosphor screen, like an old storage scope or a CRT readout, in one colour of phosphor (it has no
    /// light scheme — a CRT is dark). Every tone is the phosphor at some brightness.
    static let phosphors: [(name: String, rgb: UInt32)] = [("amber", 0xFFC870), ("green", 0x5CFF6A), ("white", 0xE6EEFF),
                                                           ("blue", 0x6FD3FF), ("red", 0xFF6A4A)]
    /// the phosphor (0xRRGGBB): one of those, or any colour from the colours panel (remembered)
    nonisolated(unsafe) static var phosphor: UInt32 = (UserDefaults.standard.object(forKey: "hudPhosphorRGB") as? Int).map { UInt32(truncatingIfNeeded: $0) & 0xFFFFFF } ?? 0xFFC870
    nonisolated(unsafe) private static var hudCache: (UInt32, TermPalette)?
    static var termHUD: TermPalette {
        let v = phosphor
        if let (i, p) = hudCache, i == v { return p }
        let r = Double((v >> 16) & 255) / 255, g = Double((v >> 8) & 255) / 255, b = Double(v & 255) / 255
        func at(_ a: Double) -> Color { Color(.sRGB, red: r * a, green: g * a, blue: b * a, opacity: 1) }
        func toWhite(_ a: Double) -> Color { Color(.sRGB, red: r + (1 - r) * a, green: g + (1 - g) * a, blue: b + (1 - b) * a, opacity: 1) }
        let p = TermPalette(bg: at(0.055), grid: Color(.sRGB, red: r, green: g, blue: b, opacity: 0.22), box: at(0.085), row: at(0.085),
                            fill: at(0.4), border: at(0.6), faint: at(0.28), text: at(1), dim: at(0.7), cable: at(0.95),
                            bar: at(0.055), selected: toWhite(0.6), keyword: toWhite(0.6), function: toWhite(0.35),
                            variable: at(0.78), number: at(1), string: at(1), comment: at(0.46), type: toWhite(0.6))
        hudCache = (v, p)
        return p
    }
    /// The device type as the code skins' box titles show it: `(i/o)`, `(ut)`, `(dy)` …
    static func categoryTag(_ c: String) -> String {
        switch c {
        case "I/O": return "i/o"
        case "Clock": return "clk"
        case "Sequencing": return "seq"
        case "Loop & Grain": return "lg"
        case "Instruments": return "ins"
        case "Effects": return "fx"
        case "Dynamics": return "dy"
        case "Modulation": return "mod"
        case "Utility": return "ut"
        default: return String(c.lowercased().prefix(3))
        }
    }
    static var term: TermPalette { negative ? termDark : (skin == 2 ? termHUD : (light ? termLight : termDark)) }
    /// A background picture is set: the canvas is white ink on black, laid over the picture in difference mode —
    /// the black boxes vanish (see-through) and every line is the picture in negative.
    nonisolated(unsafe) static var negative: Bool = FileManager.default.fileExists(atPath:
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("polje nieuk/background-picture").path)
    /// whether the skin's own colours are light (hud never is)
    static var looksLight: Bool { code ? (skin == 1 && light) : light }

    static var bg: Color { CustomColours.colour(.background) ?? defaultBg }
    static var defaultBg: Color { code ? term.bg : (light ? Color(white: 0.94) : .black) }
    static var gridDot: Color { CustomColours.gridDot() ?? (code ? term.grid : (light ? Color.black.opacity(0.10) : Color.white.opacity(0.07))) }
    /// a custom window colour brings its own tones for everything drawn in and around the boxes
    private static var win: CustomColours.WindowPalette? { CustomColours.windowPalette() }
    /// whether boxes are light (scheme, or a light custom window colour) — for outlines that need contrast
    static var boxIsLight: Bool { win?.isLight ?? looksLight }
    static var box: Color { win?.box ?? defaultBox }
    static var defaultBox: Color { code ? term.box : (light ? Color(white: 0.995) : Color(white: 0.055)) }
    static var border: Color { inked(rawBorder) }
    private static var rawBorder: Color { win?.border ?? (code ? term.border : (light ? Color(white: 0.72) : Color(white: 0.24))) }
    static var selected: Color { textMode && win != nil ? win!.text : (code ? term.selected : (win?.text ?? (light ? .black : .white))) }
    static var text: Color { inked(rawText) }
    private static var rawText: Color { win?.text ?? (code ? term.text : (light ? Color(white: 0.08) : Color(white: 0.92))) }
    static var dim: Color { inked(rawDim) }
    private static var rawDim: Color { win?.dim ?? (code ? term.dim : (light ? Color(white: 0.45) : Color(white: 0.5))) }
    static var faint: Color { inked(rawFaint) }
    private static var rawFaint: Color { win?.faint ?? (code ? term.faint : (light ? Color(white: 0.72) : Color(white: 0.3))) }
    /// terminal: rows are the box itself (a custom background's lighter row tone made the dark stripes differ from box to box)
    static var row: Color { textMode ? box : (win?.row ?? (code ? term.row : (light ? Color(white: 0.91) : Color(white: 0.1)))) }
    static var fill: Color { inked(rawFill) }
    private static var rawFill: Color { win?.fill ?? (code ? term.fill : (light ? Color(white: 0.78) : Color(white: 0.24))) }
    static var cable: Color { inked(rawCable) }
    private static var rawCable: Color { negative ? Color(white: 0.8) : (CustomColours.colour(.cables) ?? defaultCable) }
    static var defaultCable: Color { CustomColours.defaultCable() ?? (code ? term.cable : (light ? Color(white: 0.4) : Color(white: 0.55))) }
    static var bar: Color { win?.box ?? (code ? term.bar : (light ? Color(white: 0.97) : .black)) }
    /// text drawn on top of a `text`-coloured highlight
    static var inverse: Color { win?.box ?? (code ? term.box : (light ? .white : .black)) }
    /// alternating-lane shading in the piano / drum roll
    /// (terminal: a faint tint of the ink, not a dark band — dark stripes stood out from the calm screen)
    static var shade: Color { textMode ? text.opacity(boxIsLight ? 0.035 : 0.045) : (boxIsLight ? Color.black.opacity(0.06) : Color.black.opacity(0.35)) }
    /// notes in the rolls: the bars' grey in the terminal skins (full ink stood out too hard), text otherwise
    static var note: Color { code ? text.opacity(inkAlpha(0.5)) : text }
    /// A see-through amount that turns solid as the contrast goes past the middle (at full contrast bars,
    /// knobs and notes are full ink).
    static func inkAlpha(_ base: Double) -> Double { base + (1 - base) * min(max((ink - 0.5) * 2, 0), 1) }
    /// The contrast of everything drawn on the boxes (colours panel): 0.5 as designed, up to full ink (black on
    /// light, white on dark) at 1, fading toward the box colour below 0.5. Remembered.
    nonisolated(unsafe) static var ink: Double = (UserDefaults.standard.object(forKey: "ink") as? Double) ?? 0.5
    private struct InkKey: Hashable { let c: Color; let ink: Double; let light: Bool }
    nonisolated(unsafe) private static var inkCache: [InkKey: Color] = [:]
    static func inked(_ c: Color) -> Color {
        let k = ink - 0.5
        guard abs(k) > 0.005 else { return c }
        let key = InkKey(c: c, ink: ink, light: boxIsLight)
        if let hit = inkCache[key] { return hit }
        if inkCache.count > 600 { inkCache.removeAll() }
        func parts(_ v: UInt32) -> (Double, Double, Double) { (Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255) }
        let from = parts(rgbValue(c))
        var to: (Double, Double, Double), a: Double
        if k > 0 {
            // more: everything pushed toward full ink — the terminal's lines colour when one is chosen, or black
            // / white (pushing toward white washed a chosen colour out)
            if textMode, !negative, let lines = CustomColours.colour(.cables) { to = parts(rgbValue(lines)) }
            else { to = boxIsLight ? (0, 0, 0) : (1, 1, 1) }
            a = min(k * 2, 1) * 0.9
        } else {
            // less: a ceiling on how far anything stands out from the box — the brightest come down first, so
            // everything ends up equally quiet (pulling all of it part way only hid the quiet parts)
            let box = parts(rgbValue(rawBox))
            func lum(_ p: (Double, Double, Double)) -> Double { 0.2126 * p.0 + 0.7152 * p.1 + 0.0722 * p.2 }
            let full = abs((boxIsLight ? 0 : 1) - lum(box))
            let cap = full * (1 - min(-k * 2, 1) * 0.8)
            let d = abs(lum(from) - lum(box))
            to = box; a = d > cap && d > 0.0001 ? 1 - cap / d : 0
        }
        #if os(macOS)
        let alpha = Double(NSColor(c).alphaComponent)
        #else
        var al: CGFloat = 1; UIColor(c).getWhite(nil, alpha: &al); let alpha = Double(al)
        #endif
        let out = Color(.sRGB, red: from.0 + (to.0 - from.0) * a, green: from.1 + (to.1 - from.1) * a,
                        blue: from.2 + (to.2 - from.2) * a, opacity: alpha)
        inkCache[key] = out
        return out
    }
    private static var rawBox: Color { win?.box ?? defaultBox }

    /// syntax colours: the terminal skin's, or plain text / dim in the classic one
    static var keyword: Color { inked(rawKeyword) }
    private static var rawKeyword: Color { textMode && win != nil ? win!.text : code ? term.keyword : rawText }
    static var function: Color { inked(rawFunction) }
    private static var rawFunction: Color { textMode && win != nil ? win!.text : code ? term.function : rawText }
    static var variable: Color { inked(rawVariable) }
    private static var rawVariable: Color { textMode && win != nil ? win!.dim : code ? term.variable : rawDim }
    static var number: Color { inked(rawNumber) }
    private static var rawNumber: Color { textMode && win != nil ? win!.text : code ? term.number : rawText }
    static var string: Color { inked(rawString) }
    private static var rawString: Color { textMode && win != nil ? win!.text : code ? term.string : rawText }
    static var comment: Color { inked(rawComment) }
    private static var rawComment: Color { textMode && win != nil ? win!.faint : code ? term.comment : rawDim }
    // piano keys keep looking like a piano in both schemes
    // (terminal / hud: the keys in the screen's own greys, outlined very pale)
    static var keyWhite: Color { code ? box : (boxIsLight ? .white : Color(white: 0.92).opacity(0.85)) }
    static var keyBlack: Color { code ? text.opacity(0.35) : (boxIsLight ? Color(white: 0.15) : .black) }
    static var keyWhiteLit: Color { code ? text.opacity(0.55) : (boxIsLight ? Color(white: 0.62) : Color(white: 0.5)) }
    static var keyBlackLit: Color { code ? text.opacity(0.8) : (boxIsLight ? Color(white: 0.5) : Color(white: 0.92).opacity(0.75)) }
    /// the outline between keys
    static var keyGap: Color { code ? faint.opacity(0.55) : (boxIsLight ? border : box) }

    // the only colours
    static let rec = Color(red: 1.0, green: 0.23, blue: 0.2)
    // meters: green / yellow / red — on hud's one-colour tube, the phosphor at three brightnesses
    private static let classicGreen = Color(red: 0.25, green: 0.85, blue: 0.35)
    private static let classicYellow = Color(red: 1.0, green: 0.82, blue: 0.2)
    private static let classicRed = Color(red: 1.0, green: 0.23, blue: 0.2)
    // terminal: the meters in the screen's greys too (bright green and yellow shouted over everything)
    static var meterGreen: Color { skin == 2 ? termHUD.dim : textMode ? fill : classicGreen }
    static var meterYellow: Color { skin == 2 ? termHUD.text : textMode ? dim : classicYellow }
    static var meterRed: Color { skin == 2 ? termHUD.selected : classicRed }

    /// a scale for the code skins' font so every label keeps the width the layout was made for (SF Mono's 0.6 em)
    static let pixelFontScale: CGFloat = 1     // Geist Mono is 0.6 em wide, like SF Mono
    /// Every monospaced word in the app: SF Mono, or Geist Mono in the code skins (terminal, hud).
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard code, PixelFont.registered else { return .system(size: size, weight: weight, design: .monospaced) }
        let bold = weight == .semibold || weight == .bold || weight == .heavy || weight == .black
        return .custom(bold ? PixelFont.boldName : PixelFont.name, fixedSize: size * pixelFontScale)
    }
    /// The same for Core Text (native drawing, text fields).
    static func ctFont(_ size: CGFloat, bold: Bool) -> CTFont {
        if code && PixelFont.registered { return CTFontCreateWithName((bold ? PixelFont.boldName : PixelFont.name) as CFString, size * pixelFontScale, nil) }
        #if os(macOS)
        return NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular) as CTFont
        #else
        return UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .semibold : .regular) as CTFont
        #endif
    }

    static var mono: Font { font(11) }
    static var monoSmall: Font { font(9) }
    static var title: Font { font(11, .semibold) }
    /// The top bar: one size for every word and number in it, so they all sit on one line.
    static var barFont: Font { font(10) }
    static var barFontBold: Font { font(10, .semibold) }
}

/// Hardware channel counts the in/out boxes show ports for.
struct HardwareCounts: Equatable {
    var inputs: Int
    var outputs: Int
}

/// Box geometry, computed (not measured) so cables, ports and hit-testing always agree.
/// Signal flows left → right: inlets and parameter inlets on the left edge, outlets on the right.
/// Which ports of each box have cables (kept up to date by AppModel) — collapsed boxes show only these.
struct PortUsage {
    var ins = Set<Int>()     // audio inlets and parameter ports (≥ kParamPortBase)
    var outs = Set<Int>()
}

@MainActor
enum BoxLayout {
    static var usage: [UUID: PortUsage] = [:]

    static func rebuildUsage(_ patch: Patch) {
        var u: [UUID: PortUsage] = [:]
        for c in patch.cables {
            u[c.toNode, default: PortUsage()].ins.insert(c.toPort)
            u[c.fromNode, default: PortUsage()].outs.insert(c.fromPort)
        }
        usage = u
    }

    /// Collapsed: the patched ports, in display order (audio inlets first, then parameters in row order).
    static func collapsedLeft(_ node: PatchNode, _ spec: ModuleSpec) -> [Int] {
        let used = usage[node.id]?.ins ?? []
        let audio = spec.inputs.indices.filter { used.contains($0) }
        let params = rowParams(spec, node).map { kParamPortBase + $0 }.filter { used.contains($0) }
        let triggers = spec.params.indices.filter { spec.params[$0].isTrigger }.map { kParamPortBase + $0 }.filter { used.contains($0) }
        return audio + params + triggers
    }
    static func collapsedRight(_ node: PatchNode, _ spec: ModuleSpec) -> [Int] {
        let used = usage[node.id]?.outs ?? []
        return spec.outputs.indices.filter { used.contains($0) }
    }
    static func collapsedRows(_ node: PatchNode, _ spec: ModuleSpec) -> Int {
        max(collapsedLeft(node, spec).count, collapsedRight(node, spec).count)
    }
    private static func collapsedY(_ k: Int) -> CGFloat { header + 3 + CGFloat(k) * portRow + portRow / 2 }

    /// Label for any port number (audio inlet or parameter).
    static func inletName(_ spec: ModuleSpec, _ port: Int) -> String {
        if port >= kParamPortBase {
            let i = port - kParamPortBase
            return i < spec.params.count ? spec.params[i].name : "?"
        }
        return port < spec.inputs.count ? spec.inputs[port] : "?"
    }

    static let header: CGFloat = 22
    static let portRow: CGFloat = 15
    static let readout: CGFloat = 20
    static let row: CGFloat = 20
    static let port: CGFloat = 9
    static let paramPort: CGFloat = 7

    static func width(_ kind: String) -> CGFloat {
        switch kind {
        case "in", "out": return 132
        case "looper", "sampler", "tape": return 300
        case "stretch": return 280
        case "peq": return 320
        case "keys": return 300
        case "seq": return 320
        case "turing": return 220
        case "roll", "drums": return 410            // grid + outlet column beside it
        case "rack": return 480
        case "drumsynth": return 420
        case "fivebraids", "fiveplaits": return 320
        case "fm": return 300
        case "plugin": return 240
        case "slider": return 200
        case "knob": return 240
        case "comp": return 240
        case "scope": return 320
        case "wave": return 300
        case "chord": return 220
        case "arrange": return 680
        default: return 186
        }
    }

    /// Width as drawn: the user's resized width, never narrower than the module's default.
    /// Default width for this box — slider / knob grow with their number of controls.
    static func defaultWidth(_ node: PatchNode) -> CGFloat {
        switch node.kind {
        case "slider": return max(width(node.kind), CGFloat(ControlsLayout.count(node.params["count"] ?? 2)) * 44 + 20 + sideOutletColumn)
        case "knob": return max(width(node.kind), CGFloat(min(ControlsLayout.count(node.params["count"] ?? 2), 4)) * 56 + 20 + sideOutletColumn)
        default: return width(node.kind)
        }
    }

    /// Default display height — knob gets a second row of full-size knobs past four.
    static func defaultReadoutHeight(_ node: PatchNode) -> CGFloat {
        if node.kind == "knob" && ControlsLayout.count(node.params["count"] ?? 2) > 4 { return readoutHeight(node.kind) * 2 - 10 }
        if node.kind == "arrange" { return arrangeTop + CGFloat(min(arrangeTracks(node), arrangeShown)) * arrangeLane + arrangeBottom }
        return readoutHeight(node.kind)
    }

    /// Free text: sized to what's written (monospaced 12 pt).
    static func textSize(_ node: PatchNode) -> CGSize {
        let lines = (node.text ?? "text").components(separatedBy: "\n")
        let longest = lines.map(\.count).max() ?? 4
        return CGSize(width: CGFloat(max(longest, 4)) * 7.3 + 14, height: CGFloat(max(lines.count, 1)) * 15 + 8)
    }

    static func width(_ node: PatchNode) -> CGFloat {
        if node.kind == "text" { return textSize(node).width }
        let d = defaultWidth(node)
        guard let w = node.w, w.isFinite else { return d }
        return min(max(CGFloat(w), d), 1600)
    }

    /// Display height as drawn: the user's resized height, never shorter than the default.
    /// samplerack / drumsynth: L, R, then one outlet per drum-roll row (a pad / voice on its own chain).
    static func hasLaneOutlets(_ kind: String) -> Bool { kind == "rack" || kind == "drumsynth" }

    /// arrange: toolbar + ruler at the top of its display, then one lane per track; each track's inlets and
    /// outlets sit level with its lane.
    static let arrangeTop: CGFloat = 38
    static let arrangeLane: CGFloat = 26
    /// under the lanes: the timeline's scrollbar, then the clip gain / transpose strip
    static let arrangeBottom: CGFloat = 36
    /// tracks a new box shows (taller boxes show more; the right-hand scrollbar reaches the rest)
    static let arrangeShown = 8
    /// The tracks in view: the first one, how many, how tall each lane is.
    static func arrangeView(_ node: PatchNode) -> (first: Int, shown: Int, laneH: CGFloat) {
        let n = arrangeTracks(node)
        let avail = max(readoutHeight(node) - arrangeTop - arrangeBottom, 8)
        let shown = min(n, max(1, Int((avail + 0.5) / arrangeLane)))
        let first = min(max(Int((node.params["vscroll"] ?? 0).rounded()), 0), n - shown)
        return (first, shown, avail / CGFloat(shown))
    }
    static func arrangeLaneVisible(_ node: PatchNode, _ lane: Int) -> Bool {
        let v = arrangeView(node)
        return lane >= v.first && lane < v.first + v.shown
    }
    static func arrangeTracks(_ node: PatchNode) -> Int { ArrangeLayout.count(node.params["tracks"]) }
    static func arrangeLaneHeight(_ node: PatchNode) -> CGFloat { arrangeView(node).laneH }
    /// A track's port: by its lane, or (scrolled out of view) on the top / bottom edge of the tracks.
    static func arrangePortY(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, lane: Int, second: Bool) -> CGFloat {
        let v = arrangeView(node)
        let top = header + portsHeight(node, spec, hw) + arrangeTop
        let k = lane - v.first
        if k < 0 { return top }
        if k >= v.shown { return top + CGFloat(v.shown) * v.laneH }
        // the pair sits together at the lane's middle, a port row apart (like the outlets on other boxes)
        let half = min(portRow, v.laneH * 0.45) / 2
        return top + CGFloat(k) * v.laneH + v.laneH / 2 + (second ? half : -half)
    }

    /// rack / drumsynth: one drum-roll row. Making the box taller makes the rows taller (the pads keep their size).
    static func padLaneHeight(_ node: PatchNode) -> CGFloat {
        let (base, lanes): (CGFloat, Int) = node.kind == "rack" ? (RackView.rollHeight / CGFloat(RackLayout.pads), RackLayout.pads)
                                                                : (DrumSynthView.laneHeight, DrumSynthLayout.voices)
        return base + max(readoutHeight(node) - defaultReadoutHeight(node), 0) / CGFloat(lanes)
    }

    static func readoutHeight(_ node: PatchNode) -> CGFloat {
        let d = defaultReadoutHeight(node)
        guard d > 0, let h = node.dh, h.isFinite else { return d }
        return min(max(CGFloat(h), d), 1200)
    }

    /// Boxes with a display grow in both directions; the rest only get wider.
    static func resizable(_ kind: String) -> (width: Bool, height: Bool) {
        (kind != "in" && kind != "out", readoutHeight(kind) > 0)
    }

    static func hasReadout(_ kind: String) -> Bool {
        ["clock", "looper", "grain", "rec", "comp", "limit", "repeat", "gain", "mix", "smix",
         "sampler", "stretch", "peq", "keys", "seq", "turing", "roll", "drums", "slider", "knob", "lfo", "rack", "drumsynth", "scope", "wave", "chord", "fm", "plugin", "midi", "arrange", "tape", "fivebraids", "fiveplaits"].contains(kind)
    }

    /// Height of the live area under the ports (waveforms and curves are taller).
    static func readoutHeight(_ kind: String) -> CGFloat {
        switch kind {
        case "rec": return 48 + 12 * 15 + 2     // REC / time, "open file location", the 12 newest recordings
        case "looper", "stretch": return 104
        case "tape": return 150
        case "sampler": return 122
        case "peq": return 150
        case "keys": return 72
        case "seq": return 100
        case "turing": return 74
        case "roll": return 168 + 34          // the grid, then the velocity lane
        case "drums": return 8 * portRow + 6    // one lane per outlet row, lined up
        case "slider": return 180
        case "knob": return 100
        case "rack": return 16 * 9 + 8 + 4 * 42 + 3 * 4 + 8
        case "drumsynth": return 4 * 14 + 8 + 42 + 8
        case "fivebraids", "fiveplaits": return 22 + 28 + 90 + 16 + 26 + 4 + 36   // chord name, the voice numbers, faders, switches, edit one / all
        case "comp": return 92
        case "lfo": return 56
        case "fm": return 104                 // voice name, operators, the selected one's envelope
        case "plugin": return 104             // name + edit, what it is, what each knob moves
        case "midi": return 48                // in device, out device
        case "arrange": return 38 + 8 * 26 + 36   // toolbar, ruler, 8 lanes, scrollbar + clip strip
        case "clock": return 40               // tempo line + ▶ ❚❚ ■
        case "scope": return 160
        case "wave": return 170
        case "chord": return 58
        default: return hasReadout(kind) ? readout : 0
        }
    }

    /// Visible inlet/outlet names. in/out show as many ports as the interface has channels.
    static func ports(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts) -> (ins: [String], outs: [String]) {
        switch node.kind {
        // Show the interface's channels — and never hide a port that still has a cable
        // (e.g. when the disting is unplugged and a 1-channel mic takes over).
        case "in":
            let used = (usage[node.id]?.outs.max() ?? -1) + 1
            return ([], Array(spec.outputs.prefix(max(hw.inputs, used, 1))))
        case "out":
            let used = (usage[node.id]?.ins.filter { $0 < kParamPortBase }.max() ?? -1) + 1
            return (Array(spec.inputs.prefix(max(hw.outputs, used, 1))), [])
        case "mix": return (Array(spec.inputs.prefix(MixerLayout.channels(node.params["chans"] ?? 1))), spec.outputs)
        case "smix": return (Array(spec.inputs.prefix(2 * MixerLayout.channels(node.params["chans"] ?? 1))), spec.outputs)
        case "arrange":
            // a pair of inlets / outlets per track shown
            let n = arrangeTracks(node)
            return (Array(spec.inputs.prefix(2 * n)), Array(spec.outputs.prefix(3 + 2 * n)))
        case "div":
            // outlet labels follow each output's division
            return (spec.inputs, (0..<spec.outputs.count).map { k in
                let v = node.params["d\(k + 1)"] ?? Float(k + 1)
                return "÷\(v.isFinite ? Int(v.rounded()) : k + 1)"
            })
        case "slider", "knob":
            let used = (usage[node.id]?.outs.max() ?? -1) + 1
            return ([], Array(spec.outputs.prefix(max(ControlsLayout.count(node.params["count"] ?? 2), used))))
        default: return (spec.inputs, spec.outputs)
        }
    }

    /// five braids: its voices' ▶ / on-off live in the display, under each voice
    static func hasTriggerRow(_ spec: ModuleSpec) -> Bool { !FiveBraidsLayout.kinds.contains(spec.kind) && spec.params.contains { $0.isTrigger } }

    /// Parameter indices drawn as rows (triggers share one button row above them).
    /// eq only shows the bands that are switched on.
    /// How many rows the box makes room for. samplerack / drumsynth: the most any pad's selection shows (the
    /// selected pad's rows plus other pads' rows with cables), so picking another pad doesn't resize the box.
    static func rowCount(_ spec: ModuleSpec, _ node: PatchNode) -> Int {
        guard ["rack", "drumsynth", "fivebraids", "fiveplaits"].contains(spec.kind) else { return rowParams(spec, node).count }
        let pads = spec.kind == "rack" ? RackLayout.pads : FiveBraidsLayout.kinds.contains(spec.kind) ? FiveBraidsLayout.voices : DrumSynthLayout.voices
        var n = node, most = 0
        for k in 0..<pads { n.params["sel"] = Float(k); most = max(most, rowParams(spec, n).count) }
        return most
    }

    static func rowParams(_ spec: ModuleSpec, _ node: PatchNode) -> [Int] {
        var all = spec.params.indices.filter { !spec.params[$0].isTrigger }
        // roll: where its view sits is set by the scrollbar beside the grid, not a row
        if spec.kind == "roll" { all.removeAll { spec.params[$0].key == "low" } }
        // tape: the mode first, then what that mode needs (reels: loop at the end; tape loop: its length)
        if spec.kind == "tape" {
            let loopMode = (node.params["mode"] ?? 0) > 0.5, synced = (node.params["sync"] ?? 3).rounded() > 0
            let order = loopMode ? ["mode", "sync"] + (synced ? [] : ["ltime"]) + ["keep"] : ["mode"]
            let hide: Set<String> = loopMode ? ["loop"] : ["sync", "ltime"]
            let first = order.compactMap { k in all.first { spec.params[$0].key == k } }
            all = first + all.filter { !first.contains($0) && !hide.contains(spec.params[$0].key) }
        }
        // the algorithm/type selector is stored last (so old cables keep their slots) but shown first
        if let a = all.firstIndex(where: { spec.params[$0].key == "algo" }) { all.insert(all.remove(at: a), at: 0) }
        // voices is stored last too (old cables keep their slots); shown second, under the engine / shape
        if let a = all.firstIndex(where: { spec.params[$0].key == "voices" }) { all.insert(all.remove(at: a), at: min(1, all.count - 1)) }
        // attack is stored last too (old cables keep their slots) but sits just before decay
        if let a = all.firstIndex(where: { spec.params[$0].key == "attack" }),
           spec.params.contains(where: { $0.key == "decay" }) {
            let idx = all.remove(at: a)
            if let d = all.firstIndex(where: { spec.params[$0].key == "decay" }) { all.insert(idx, at: d) } else { all.append(idx) }
        }
        if spec.kind == "mix" || spec.kind == "smix" {
            let n = MixerLayout.channels(node.params["chans"] ?? 1)
            let showPans = (node.params["pans"] ?? 0) > 0.5
            let patched = usage[node.id]?.ins ?? []
            // channel count, every level, master, "show pans" — then, when shown, all the pans together below
            let levels = (0..<n).map { 1 + 2 * $0 }
            let pans = (0..<n).map { 2 + 2 * $0 }.filter { showPans || patched.contains(kParamPortBase + $0) }
            return [0] + levels + [MixerLayout.masterIndex, MixerLayout.showPansIndex] + pans
        }
        if spec.kind == "rack" {
            // the global rows, then only the selected pad's own (mute / solo live on the pads)
            let sel = Int((node.params["sel"] ?? 0).rounded())
            let b = RackLayout.base(min(max(sel, 0), RackLayout.pads - 1))
            let patched = usage[node.id]?.ins ?? []
            return (0..<RackLayout.globals).map { $0 } + (b..<b + 5).map { $0 }
                + all.filter { $0 >= RackLayout.globals && !($0 >= b && $0 < b + 5) && patched.contains(kParamPortBase + $0) }
        }
        if spec.kind == "fm" {
            // the main rows, then the selected operator's (the rest still play: a sysex voice sets them)
            let sel = min(max(Int((node.params["sel"] ?? 0).rounded()), 0), FMLayout.ops - 1)
            let b = FMLayout.base(sel)
            let patched = usage[node.id]?.ins ?? []
            let shown = FMLayout.shownGlobals + FMLayout.shownOp.map { b + $0 }
            return shown + all.filter { !shown.contains($0) && patched.contains(kParamPortBase + $0) }
        }
        if spec.kind == "drumsynth" {
            let sel = Int((node.params["sel"] ?? 0).rounded())
            let b = DrumSynthLayout.base(min(max(sel, 0), DrumSynthLayout.voices - 1))
            let patched = usage[node.id]?.ins ?? []
            let n = DrumSynthLayout.shown
            return (0..<DrumSynthLayout.globals).map { $0 } + (b..<b + n).map { $0 }
                + all.filter { $0 >= DrumSynthLayout.globals && !($0 >= b && $0 < b + n) && patched.contains(kParamPortBase + $0) }
        }
        if FiveBraidsLayout.kinds.contains(spec.kind) {
            // the shared rows, then the selected voice's (the faders show one setting of all five)
            let sel = min(max(Int((node.params["sel"] ?? 0).rounded()), 0), FiveBraidsLayout.voices - 1)
            let b = FiveBraidsLayout.base(sel), n = FiveBraidsLayout.perVoice, g = FiveBraidsLayout.globals
            let patched = usage[node.id]?.ins ?? []
            return (0..<g).map { $0 } + (b..<b + n).map { $0 }
                + all.filter { $0 >= g && !($0 >= b && $0 < b + n) && patched.contains(kParamPortBase + $0) }
        }
        if spec.kind == "slider" || spec.kind == "knob" {
            // the controls themselves live in the display; their rows appear only while CV is patched into them
            let patched = usage[node.id]?.ins ?? []
            return all.filter { $0 < 3 || patched.contains(kParamPortBase + $0) }
        }
        guard spec.kind == "peq" else { return all }
        let n = ParametricEQ.bandCount(node.params["bands"] ?? 0)
        return all.filter { $0 < 2 || ($0 - 2) / 3 < n }
    }

    /// div: each outlet sits on the right edge of its own "÷" parameter row, so the port rows above
    /// only hold the inlets (no dead space).
    static func rowOutlets(_ kind: String) -> Bool { kind == "div" }
    static func outletParam(_ kind: String, _ i: Int) -> Int? { kind == "div" ? DividerLayout.divIndex(i) : nil }

    static func portRows(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts) -> Int {
        let p = ports(node, spec, hw)
        if hasLaneOutlets(node.kind) { return max(p.ins.count, 2) }
        if fiveBraidsCompact(node) { return 2 }              // pitch / trig, L / R: the voices' own sit beside the faders      // the pad / voice outlets sit beside the drum roll's rows
        if node.kind == "arrange" { return 3 }
        if node.kind == "tape" { return 0 }                  // its ports sit down the deck's sides
        if node.kind == "slider" || node.kind == "knob" { return p.outs.count + 1 }   // the controls' outlets, then multi                            // mix L / R, multi; the tracks' ports sit by their lanes
        return rowOutlets(node.kind) ? p.ins.count : max(p.ins.count, p.outs.count)
    }

    /// slider / knob: the display sits beside the outlet column instead of under the port rows.
    static func sideDisplay(_ kind: String) -> Bool { ["slider", "knob", "drums", "roll"].contains(kind) }
    static let sideOutletColumn: CGFloat = 30

    /// Height of the part between the title and the parameter rows (ports + display).
    static func bodyHeight(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts) -> CGFloat {
        sideDisplay(node.kind) ? max(portsHeight(node, spec, hw), readoutHeight(node) + 6)
                               : portsHeight(node, spec, hw) + readoutHeight(node)
    }

    static func portsHeight(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts) -> CGFloat {
        let r = portRows(node, spec, hw)
        return r > 0 ? CGFloat(r) * portRow + 6 : 0
    }

    static func height(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts) -> CGFloat {
        if node.kind == "text" { return textSize(node).height }
        if node.collapsed {
            // title, patched ports, and the module's display (waveform, EQ curve, meters …)
            let r = collapsedRows(node, spec)
            let display = readoutHeight(node)
            return header + (r > 0 ? CGFloat(r) * portRow + 6 : 0) + (display > 0 ? display + 6 : 0)
        }
        let rows = rowCount(spec, node) + (hasTriggerRow(spec) ? 1 : 0)
        return header + bodyHeight(node, spec, hw)
            + (rows > 0 ? CGFloat(rows) * row + 4 : 0) + 4
    }

    /// five braids: the voices' own ins and outs sit beside the faders, in the display's gutters, instead of five
    /// more port rows (at every size: the rows only left a gap above the display)
    static func fiveBraidsCompact(_ node: PatchNode) -> Bool { FiveBraidsLayout.kinds.contains(node.kind) && !node.collapsed }
    static let fiveBraidsGutter: CGFloat = 14
    /// voice k's port, from the display's top: straight on under pitch / trig and L / R, one port row apart, the
    /// display starting beside them
    static func fiveBraidsPortY(_ k: Int) -> CGFloat { CGFloat(k) * portRow + portRow / 2 - 3 }

    /// tape: port i's height down the deck (from the display's top), inlets on the left, outlets on the right.
    static func tapePortY(_ i: Int) -> CGFloat { 14 + CGFloat(i) * 18 }

    static func inlet(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, _ i: Int) -> CGPoint {
        var y = header + 3 + CGFloat(i) * portRow + portRow / 2
        if node.kind == "tape" && !node.collapsed { y = header + tapePortY(i) }
        if node.kind == "arrange" && !node.collapsed { y = arrangePortY(node, spec, hw, lane: i / 2, second: i % 2 == 1) }
        if fiveBraidsCompact(node) && i >= 2 { y = header + portsHeight(node, spec, hw) + fiveBraidsPortY(i - 2) }
        if node.collapsed {
            y = collapsedLeft(node, spec).firstIndex(of: i).map(collapsedY) ?? header / 2
        }
        return CGPoint(x: node.x, y: node.y + y)
    }

    static func outlet(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, _ i: Int) -> CGPoint {
        var y = header + 3 + CGFloat(i) * portRow + portRow / 2
        if node.kind == "tape" && !node.collapsed { y = header + tapePortY(i) }
        if !node.collapsed, let pi = outletParam(node.kind, i), let ry = paramRowY(node, spec, hw, pi) { y = ry }
        if !node.collapsed && hasLaneOutlets(node.kind) && i >= 2 {
            // samplerack / drumsynth: pad (voice) k's outlet is level with its row in the drum roll
            let lane = padLaneHeight(node)
            y = header + portsHeight(node, spec, hw) + 4 + CGFloat(i - 2) * lane + lane / 2
        }
        if (node.kind == "slider" || node.kind == "knob") && !node.collapsed && i == ControlsLayout.multiOutlet {
            y = header + 3 + CGFloat(ports(node, spec, hw).outs.count) * portRow + portRow / 2
        }
        if fiveBraidsCompact(node) && i >= 2 { y = header + portsHeight(node, spec, hw) + fiveBraidsPortY(i - 2) }
        if node.kind == "arrange" && !node.collapsed && i >= 3 { y = arrangePortY(node, spec, hw, lane: (i - 3) / 2, second: (i - 3) % 2 == 1) }
        if node.collapsed {
            y = collapsedRight(node, spec).firstIndex(of: i).map(collapsedY) ?? header / 2
        }
        return CGPoint(x: node.x + width(node), y: node.y + y)
    }

    /// Local y (inside the box) of the centre of a parameter's row.
    static func paramRowY(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, _ param: Int) -> CGFloat? {
        if node.collapsed {
            return collapsedLeft(node, spec).firstIndex(of: kParamPortBase + param).map(collapsedY) ?? header / 2
        }
        guard let k = rowParams(spec, node).firstIndex(of: param) else { return nil }
        let k2 = k + (hasTriggerRow(spec) ? 1 : 0)
        return header + bodyHeight(node, spec, hw)
            + 2 + CGFloat(k2) * row + (row - 3) / 2
    }

    static func paramInlet(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, _ param: Int) -> CGPoint? {
        guard let y = paramRowY(node, spec, hw, param) else { return nil }
        return CGPoint(x: node.x, y: node.y + y)
    }

    /// Every port currently drawn on a box (for Pencil/mouse hover highlighting).
    static func visiblePorts(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts)
        -> [(point: CGPoint, name: String, output: Bool, port: Int)] {
        var r: [(CGPoint, String, Bool, Int)] = []
        let p = ports(node, spec, hw)
        if node.collapsed {
            for k in collapsedLeft(node, spec) {
                if let pt = destination(node, spec, hw, port: k) { r.append((pt, inletName(spec, k), false, k)) }
            }
            for k in collapsedRight(node, spec) { r.append((outlet(node, spec, hw, k), spec.outputs[k], true, k)) }
        } else {
            for k in p.ins.indices { r.append((inlet(node, spec, hw, k), p.ins[k], false, k)) }
            for k in p.outs.indices { r.append((outlet(node, spec, hw, k), p.outs[k], true, k)) }
            for k in rowParams(spec, node) {
                if let pt = paramInlet(node, spec, hw, k) { r.append((pt, spec.params[k].name, false, kParamPortBase + k)) }
            }
        }
        return r.map { (point: $0.0, name: $0.1, output: $0.2, port: $0.3) }
    }

    /// Canvas position of a cable's destination, for an audio inlet or a parameter inlet.
    static func destination(_ node: PatchNode, _ spec: ModuleSpec, _ hw: HardwareCounts, port: Int) -> CGPoint? {
        if port >= kParamPortBase { return paramInlet(node, spec, hw, port - kParamPortBase) }
        guard port < ports(node, spec, hw).ins.count else { return nil }
        return inlet(node, spec, hw, port)
    }
}

/// A text button in the app's own look (the system's grey pill didn't belong in any skin): the skin's font,
/// a thin frame, filled while pressed, faded when it can't be used.
struct ThemedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.monoSmall)
            .foregroundStyle(configuration.isPressed ? Theme.inverse : Theme.text)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: Theme.radius).fill(configuration.isPressed ? Theme.text : Theme.row))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border, lineWidth: 1))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Rectangle())
    }
}

/// A value bar in the app's own look (the same as a box's parameter rows): a track, filled up to the value.
/// Click or drag anywhere on it.
struct ThemedBar: View {
    @Binding var value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.fill.opacity(Theme.code ? 0.12 : 0.35))
                Rectangle().fill(Theme.code ? Theme.fill.opacity(Theme.inkAlpha(0.4)) : Theme.fill)
                    .frame(width: g.size.width * CGFloat(min(max(value, 0), 1)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                value = Double(min(max(v.location.x / max(g.size.width, 1), 0), 1))
            })
        }
        .frame(height: 12)
    }
}
