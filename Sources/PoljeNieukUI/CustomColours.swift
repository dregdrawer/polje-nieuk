import SwiftUI

/// User colours for the canvas background, the boxes ("windows") and the patch cords.
/// Kept separately for the dark and the light scheme, and remembered between launches.
enum CustomColours {
    enum Slot: String, CaseIterable {
        case background, windows, cables
        var title: String {
            switch self { case .background: return "background"; case .windows: return "windows"; case .cables: return "patch cords" }
        }
    }

    /// The settings key per skin, scheme and slot, made once (this is asked for constantly while drawing).
    /// Each skin keeps its own colours, so the terminal skin starts from its own palette.
    private static let keys: [[Slot: String]] = ["colour.dark.", "colour.light.", "colour.terminal.dark.", "colour.terminal.light.",
                                                          "colour.fairlight.dark.", "colour.fairlight.light."].map { pre in
        Dictionary(uniqueKeysWithValues: Slot.allCases.map { ($0, pre + $0.rawValue) })
    }
    private static func key(_ s: Slot) -> String { keys[min(max(Theme.skin, 0), 2) * 2 + (Theme.light ? 1 : 0)][s]! }

    /// RGBA per key, cached so drawing never touches UserDefaults
    nonisolated(unsafe) private static var cache: [String: [Double]?] = [:]
    nonisolated(unsafe) private static var paletteCache: [String: WindowPalette?] = [:]

    private static func components(_ s: Slot) -> [Double]? {
        let k = key(s)
        if let c = cache[k] { return c }
        // numbers (as saved) or numeric strings; anything else is ignored
        let a = (UserDefaults.standard.array(forKey: k) ?? []).compactMap { v -> Double? in
            if let n = v as? NSNumber { return n.doubleValue }
            if let t = v as? String { return Double(t) }
            return nil
        }
        let ok: [Double]? = a.count == 4 && a.allSatisfy({ $0.isFinite }) ? a.map { min(max($0, 0), 1) } : nil
        cache[k] = ok
        return ok
    }

    static func colour(_ s: Slot) -> Color? {
        components(s).map { Color(.sRGB, red: $0[0], green: $0[1], blue: $0[2], opacity: 1) }
    }

    /// Bumped whenever any colour or the scheme changes — live displays fold it into their signature.
    nonisolated(unsafe) static var version = 0

    static func set(_ s: Slot, _ colour: Color?) {
        let k = key(s)
        version &+= 1
        paletteCache.removeAll()
        guard let colour, let rgba = rgba(colour) else {
            cache[k] = .some(nil)
            UserDefaults.standard.removeObject(forKey: k)
            return
        }
        cache[k] = rgba
        UserDefaults.standard.set(rgba, forKey: k)
    }

    /// Perceived brightness 0…1 of an sRGB colour.
    static func luminance(_ c: [Double]) -> Double { 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2] }

    /// Everything drawn inside a box, derived from the custom window colour: rows, fills, borders and lines
    /// are steps of the same colour (lighter on a dark window, darker on a light one), and the text is
    /// light or dark — whichever reads on it.
    struct WindowPalette {
        let isLight: Bool
        let box, row, fill, border, faint, text, dim: Color
    }

    static func windowPalette() -> WindowPalette? {
        if Theme.negative { return negativePalette }
        if Theme.textMode { return terminalPalette() }
        let slot: Slot = .windows
        let k = key(slot)
        if let p = paletteCache[k] { return p }
        guard let c = components(slot) else { paletteCache[k] = .some(nil); return nil }
        let isLight = luminance(c) > 0.5
        let toward: Double = isLight ? 0 : 1                        // step toward black or white
        func step(_ a: Double) -> Color {
            Color(.sRGB, red: c[0] + (toward - c[0]) * a, green: c[1] + (toward - c[1]) * a,
                  blue: c[2] + (toward - c[2]) * a, opacity: 1)
        }
        let p = WindowPalette(isLight: isLight,
                              box: step(0), row: step(0.07), fill: step(0.22), border: step(0.24),
                              faint: step(0.34), text: step(0.9), dim: step(0.5))
        paletteCache[k] = p
        return p
    }

    /// over a background picture: black boxes (vanish in difference mode), white ink (the picture in negative)
    private static let negativePalette: WindowPalette = {
        func w(_ a: Double) -> Color { Color(.sRGB, red: a, green: a, blue: a, opacity: 1) }
        return WindowPalette(isLight: false, box: w(0), row: w(0), fill: w(0.3), border: w(0.55), faint: w(0.3), text: w(1), dim: w(0.6))
    }()

    /// terminal: the boxes are the windows colour (the background's when none is chosen), and everything drawn on
    /// them comes from one ink — the "lines" colour (the cords' slot), or light / dark tones of the box when none is chosen.
    private static func terminalPalette() -> WindowPalette? {
        let k = key(.background) + "+" + key(.windows) + "+" + key(.cables)
        if let p = paletteCache[k] { return p }
        let bgC = components(.windows) ?? components(.background), lineC = components(.cables)
        guard bgC != nil || lineC != nil else { paletteCache[k] = .some(nil); return nil }
        func parts(_ c: Color) -> [Double] {
            let v = Theme.rgbValue(c)
            return [Double((v >> 16) & 255) / 255, Double((v >> 8) & 255) / 255, Double(v & 255) / 255]
        }
        let box = bgC ?? parts(Theme.term.box)
        let isLight = luminance(box) > 0.5
        let ink = lineC ?? (isLight ? [0, 0, 0] : [1, 1, 1])
        // tones between the background (0) and the ink (1)
        func tone(_ a: Double) -> Color {
            Color(.sRGB, red: box[0] + (ink[0] - box[0]) * a, green: box[1] + (ink[1] - box[1]) * a,
                  blue: box[2] + (ink[2] - box[2]) * a, opacity: 1)
        }
        let p = WindowPalette(isLight: isLight, box: tone(0), row: tone(0), fill: tone(0.3), border: tone(0.4),
                              faint: tone(0.3), text: tone(lineC != nil ? 1 : 0.9), dim: tone(0.55))
        paletteCache[k] = p
        return p
    }

    /// Cords that show on a custom background when no cord colour is chosen.
    static func defaultCable() -> Color? {
        guard let c = components(.background) else { return nil }
        return luminance(c) > 0.5 ? Color(white: 0.35) : Color(white: 0.62)
    }

    /// Grid dots that show on a custom background (light dots on dark, dark dots on light).
    static func gridDot() -> Color? {
        guard let c = components(.background) else { return nil }
        return luminance(c) > 0.5 ? Color.black.opacity(0.12) : Color.white.opacity(0.09)
    }

    static func resetAll() { for s in Slot.allCases { set(s, nil) } }
    /// After switching scheme the other scheme's colours apply.
    static func schemeChanged() {
        version &+= 1; paletteCache.removeAll() }
    static var anyCustom: Bool { Slot.allCases.contains { colour($0) != nil } }

    private static func rgba(_ c: Color) -> [Double]? {
        #if os(macOS)
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return nil }
        return [Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent), Double(n.alphaComponent)]
        #else
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(c).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return [Double(r), Double(g), Double(b), Double(a)]
        #endif
    }
}

/// The palette popover: one picker per slot, plus reset.
struct ColourMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        // redrawn in the new colours (reading the version), but never rebuilt: a rebuild ended a drag on the contrast bar
        let _ = model.colourVersion
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.skin == 2 ? "colours · hud" : "colours · \(model.lightScheme ? "light" : "dark") scheme").font(Theme.title).foregroundStyle(Theme.text)
                Spacer()
                Button { model.showColours = false } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
            }
            if model.skin == 2 {
                // hud: one phosphor colours everything — any colour, or one of the classic tubes
                HStack {
                    Text("phosphor").font(Theme.mono).foregroundStyle(Theme.text)
                    Spacer()
                    ColourDot(colour: Binding(get: { Theme.rgb(model.hudPhosphor) }, set: { model.hudPhosphor = Theme.rgbValue($0) }))
                }
                HStack(spacing: 6) {
                    ForEach(Theme.phosphors.indices, id: \.self) { k in
                        let p = Theme.phosphors[k]
                        Button { model.hudPhosphor = p.rgb } label: {
                            RoundedRectangle(cornerRadius: 2).fill(Theme.rgb(p.rgb)).frame(width: 18, height: 12)
                                .overlay(RoundedRectangle(cornerRadius: 2).stroke(model.hudPhosphor == p.rgb ? Theme.selected : .clear, lineWidth: 1.5).padding(-2))
                        }
                        .buttonStyle(.plain)
                        .help(p.name)
                    }
                }
            }
            // hud: one phosphor colours everything; terminal: the boxes take the windows colour (the background's when none)
            ForEach(model.skin == 2 ? [] : CustomColours.Slot.allCases, id: \.self) { slot in
                HStack {
                    Text(model.skin == 1 && slot == .cables ? "lines" : slot.title).font(Theme.mono).foregroundStyle(Theme.text)
                    Spacer()
                    ColourDot(colour: binding(slot))
                    Button { CustomColours.set(slot, nil); model.coloursChanged() } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 10))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
                    .opacity(CustomColours.colour(slot) == nil ? 0.3 : 1)
                    .help("Back to the scheme's own \(slot.title) colour")
                }
            }
            // how dark (or light, on a dark scheme) the text, bars and lines are
            HStack {
                Text("contrast").font(Theme.mono).foregroundStyle(Theme.text)
                ThemedBar(value: Binding(get: { model.ink }, set: { model.ink = (($0 * 50).rounded() / 50) }))
                Button { model.ink = 0.5 } label: { Image(systemName: "arrow.counterclockwise").font(.system(size: 10)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.dim)
                    .opacity(abs(model.ink - 0.5) < 0.01 ? 0.3 : 1)
                    .help("Back to the skin's own contrast")
            }
            BackgroundPictureRow(model: model)
            Divider()
            Button("Reset all to the scheme") {
                CustomColours.resetAll()
                model.ink = 0.5
                if model.skin == 2 { model.hudPhosphor = Theme.phosphors[0].rgb }
                model.coloursChanged()
            }
                .buttonStyle(ThemedButtonStyle())
                .disabled(!CustomColours.anyCustom && !(model.skin == 2 && model.hudPhosphor != Theme.phosphors[0].rgb))
        }
        .padding(14)
        .frame(width: 250)
        .background(RoundedRectangle(cornerRadius: 3).fill(Theme.box)
            .shadow(color: .black.opacity(Theme.light ? 0.18 : 0.5), radius: 10))
        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.border, lineWidth: 1))
        .padding(12)
    }

    private func binding(_ slot: CustomColours.Slot) -> Binding<Color> {
        Binding(get: {
            switch slot {
            case .background: return Theme.bg
            case .windows: return Theme.box
            case .cables: return Theme.cable
            }
        }, set: { CustomColours.set(slot, $0); model.coloursChanged() })
    }
}

/// A colour to pick, as a circle of it (the system's swatch was the only shape like it in the app). Click it for
/// the colour panel (macOS); on the iPad the system picker is a circle already.
struct ColourDot: View {
    @Binding var colour: Color
    var body: some View {
        #if os(macOS)
        Circle().fill(colour)
            .overlay(Circle().stroke(Theme.border, lineWidth: 1))
            .frame(width: 16, height: 16)
            .contentShape(Circle())
            .onTapGesture { ColourPanel.open(colour) { colour = $0 } }
        #else
        ColorPicker("", selection: $colour, supportsOpacity: false).labelsHidden()
        #endif
    }
}

#if os(macOS)
/// The shared colour panel, reporting to whichever dot opened it last.
@MainActor final class ColourPanel: NSObject {
    private static let shared = ColourPanel()
    private var set: ((Color) -> Void)?
    static func open(_ c: Color, _ set: @escaping (Color) -> Void) {
        let p = NSColorPanel.shared
        shared.set = nil                 // setting its colour below mustn't report back to the last dot
        p.showsAlpha = false
        p.color = NSColor(c)
        shared.set = set
        p.setTarget(shared)
        p.setAction(#selector(changed(_:)))
        p.isContinuous = true
        p.orderFront(nil)
    }
    @objc private func changed(_ p: NSColorPanel) { set?(Color(nsColor: p.color)) }
}
#endif
