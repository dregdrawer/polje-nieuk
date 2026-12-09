// The look of the app (Theme.swift, CustomColours.swift), the drawing calls every box uses (NativeLive.swift
// LiveGC) and where everything in a box is (Theme.swift BoxLayout, NativeBoxes.swift BoxGeo) — the same numbers
// as the Mac / iPad app, so boxes, rows, ports and cables line up identically.
#pragma once
#include "Engine.h"
#include "ModulesShared.h"
#include <set>

namespace pn {

class AppModel;

// ---------------------------------------------------------------- settings (UserDefaults)

juce::PropertiesFile& settings();

// ---------------------------------------------------------------- colours

namespace CustomColours {
    enum Slot { background = 0, windows = 1, cables = 2 };
    std::optional<juce::Colour> colour(Slot s);
    void set(Slot s, std::optional<juce::Colour> c);
    void resetAll();
    void schemeChanged();
    bool anyCustom();
    extern int version;
    struct WindowPalette { bool isLight; juce::Colour box, row, fill, border, faint, text, dim; };
    std::optional<WindowPalette> windowPalette();
    std::optional<juce::Colour> defaultCable();
    std::optional<juce::Colour> gridDot();
    const char* title(Slot s);
}

namespace Theme {
    extern bool light;
    /// the skin (view > Skin, remembered): 0 classic, 1 terminal (a text-mode screen), 2 hud (a phosphor CRT)
    extern int skin;
    /// terminal or hud: the skins drawn in the pixel font, in capitals
    inline bool code() { return skin == 1 || skin == 2; }
    /// terminal: boxes are text-mode windows (a frame, the title in it)
    inline bool textMode() { return skin == 1; }
    /// hud: boxes outlined like the readout panels on a scope screen
    inline bool outlined() { return skin == 2; }
    inline float radius() { return skin == 2 ? 4.0f : code() ? 0.0f : 3.0f; }
    /// hud's phosphor colour, 0xRRGGBB (remembered)
    extern juce::uint32 phosphor;
    struct Phosphor { const char* name; juce::uint32 rgb; };
    extern const Phosphor phosphors[5];
    /// the contrast of everything drawn on the boxes, 0...1, 0.5 as designed (remembered)
    extern double ink;
    /// a background picture is set: see-through boxes, light ink (BackgroundPicture keeps it up to date)
    extern bool negative;
    juce::Colour inked(juce::Colour c);
    /// a see-through amount that turns solid as the contrast goes past the middle
    inline float inkAlpha(float base) { return base + (1 - base) * (float) std::clamp((ink - 0.5) * 2, 0.0, 1.0); }
    /// the device type as the code skins' box titles show it: (i/o), (ut), (dy) ...
    juce::String categoryTag(const std::string& category);
    /// syntax colours: the code skins', or text / dim in the classic one
    juce::Colour keyword(); juce::Colour function(); juce::Colour variable(); juce::Colour number(); juce::Colour string(); juce::Colour comment();
    juce::Colour bg(); juce::Colour defaultBg(); juce::Colour gridDot();
    bool boxIsLight();
    juce::Colour box(); juce::Colour defaultBox(); juce::Colour border(); juce::Colour selected(); juce::Colour text();
    juce::Colour dim(); juce::Colour faint(); juce::Colour row(); juce::Colour fill(); juce::Colour cable();
    juce::Colour defaultCable(); juce::Colour bar(); juce::Colour inverse(); juce::Colour shade();
    /// notes in the rolls (the bars' grey in the code skins)
    juce::Colour note();
    juce::Colour keyWhite(); juce::Colour keyBlack(); juce::Colour keyWhiteLit(); juce::Colour keyBlackLit(); juce::Colour keyGap();
    const juce::Colour rec { juce::Colour::fromFloatRGBA(1.0f, 0.23f, 0.2f, 1.0f) };
    /// meters: green / yellow / red — in the code skins the screen's own tones
    juce::Colour meterGreen(); juce::Colour meterYellow(); juce::Colour meterRed();
    inline juce::Colour white(float w, float a = 1) { return juce::Colour::fromFloatRGBA(w, w, w, a); }
    /// the monospaced font every word in the app is set in (Menlo on the Mac build, Consolas on Windows; the pixel
    /// font in the code skins)
    juce::Font mono(float size, bool bold = false);
}

float textWidth(const juce::String& s, float size, bool bold = false);
juce::String fitText(const juce::String& s, float size, float width, bool bold = false);
inline int ri(float v) { return std::isfinite(v) ? int(std::clamp(v, -1e9f, 1e9f)) : 0; }
inline float fin(float v) { return std::isfinite(v) ? v : 0.0f; }

// ---------------------------------------------------------------- drawing (LiveGC)

using Rect = juce::Rectangle<float>;
using Pt = juce::Point<float>;

struct GC {
    juce::Graphics& g;
    /// screen pixels per drawing point (the canvas zoom and the display together): zoomed out, marks fade and grey
    /// (calm) and words too small to read become faint lines. 2 (a normal size) outside the canvas.
    float ppp = 2;
    explicit GC(juce::Graphics& gg, float pixelsPerPoint = 2) : g(gg), ppp(pixelsPerPoint) {}
    /// 1 at a normal size, down to 0.3 as the zoom shrinks the drawing (eased off by the contrast past its middle)
    static float calm(float ppp, float floor = 0.3f, float from = 0.5f, float span = 1.0f);
    float calm() const { return calm(ppp); }
    /// a mark's colour, fainter and greyer when zoomed out
    juce::Colour ink(juce::Colour c) const;
    void fill(const juce::Path& p, juce::Colour c);
    void fill(Rect r, juce::Colour c) { g.setColour(ink(c)); g.fillRect(r); }
    /// filled plainly in every skin, never faded (a box's background)
    void fillSolid(Rect r, float radius, juce::Colour c) { g.setColour(c); if (radius > 0) g.fillRoundedRectangle(r, radius); else g.fillRect(r); }
    void fillEllipse(Rect r, juce::Colour c) { g.setColour(ink(c)); g.fillEllipse(r); }
    void fillRounded(Rect r, float radius, juce::Colour c) { g.setColour(ink(c)); if (Theme::code() || radius <= 0) g.fillRect(r); else g.fillRoundedRectangle(r, radius); }
    void stroke(const juce::Path& p, juce::Colour c, float width = 1, bool round = false, std::vector<float> dash = {});
    /// a stroke at exactly its width in every skin (a knob's lit arc)
    void strokeWide(const juce::Path& p, juce::Colour c, float width);
    void strokeRect(Rect r, juce::Colour c, float width = 1) { g.setColour(ink(c)); g.drawRect(r, std::max(width, 1 / ppp)); }
    void strokeRounded(Rect r, float radius, juce::Colour c, float width = 1) {
        g.setColour(ink(c));
        if (Theme::code() || radius <= 0) g.drawRect(r, std::max(width, 1 / ppp)); else g.drawRoundedRectangle(r, radius, std::max(width, 1 / ppp));
    }
    void strokeEllipse(Rect r, juce::Colour c, float width = 1) { g.setColour(ink(c)); g.drawEllipse(r, std::max(width, 1 / ppp)); }
    void line(Pt a, Pt b, juce::Colour c, float width = 1) { g.setColour(ink(c)); g.drawLine({ a, b }, std::max(width, 1 / ppp)); }
    /// a frame round `r`, `pixels` screen pixels wide, its sides meeting at the corners
    void frame(Rect r, float pixels, juce::Colour c);
    /// text anchored like SwiftUI's draw(at:anchor:) — ax / ay 0 = left / top, 0.5 = centre, 1 = right / bottom
    void text(const juce::String& s, Pt at, float size, juce::Colour c, bool bold = false, float ax = 0.5f, float ay = 0.5f);
    void textLeft(const juce::String& s, Pt at, float size, juce::Colour c, bool bold = false) { text(s, at, size, c, bold, 0, 0.5f); }
    void textRight(const juce::String& s, Pt at, float size, juce::Colour c, bool bold = false) { text(s, at, size, c, bold, 1, 0.5f); }
    /// a left-to-right gradient across `r`, shown up to `upTo` of its width
    void fillGradient(Rect r, const std::vector<std::pair<juce::Colour, float>>& stops, float upTo = 1);
    template <class F> void dimmed(float alpha, F body) {
        if (alpha >= 1) { body(); return; }
        g.beginTransparencyLayer(alpha); body(); g.endTransparencyLayer();
    }
    template <class F> void clipped(Rect r, F body) {
        juce::Graphics::ScopedSaveState s(g);
        g.reduceClipRegion(r.getSmallestIntegerContainer());
        body();
    }
    template <class F> void translated(Pt d, F body) {
        juce::Graphics::ScopedSaveState s(g);
        g.addTransform(juce::AffineTransform::translation(d.x, d.y));
        body();
    }
};

// ---------------------------------------------------------------- box geometry (BoxLayout)

struct HardwareCounts { int inputs = 12, outputs = 8; bool operator==(const HardwareCounts& o) const { return inputs == o.inputs && outputs == o.outputs; } };
struct PortUsage { std::set<int> ins, outs; };

namespace MixerLayout {
    constexpr int maxChannels = 16, masterIndex = 1 + 2 * maxChannels, showPansIndex = masterIndex + 1, channelMeterBase = 8;
    constexpr int muteBase = showPansIndex + 1, soloBase = muteBase + maxChannels;     // smix: M / S per channel
    inline int channels(float v) { static const int c[] = { 2, 4, 8, 16 }; return c[clampIndex(v, 4)]; }
}
namespace ControlsLayout {
    constexpr int maxControls = 8;
    inline int count(float v) { static const int c[] = { 1, 2, 4, 8 }; return c[clampIndex(v, 4)]; }
    inline int valueIndex(int k) { return 3 + k; }
    extern const std::vector<std::string> ranges;
}

namespace BoxLayout {
    extern std::map<juce::String, PortUsage> usage;
    void rebuildUsage(const Patch& p);
    constexpr float header = 22, portRow = 15, readout = 20, row = 20, port = 9, paramPort = 7, sideOutletColumn = 30, pad = 12;
    float param(const PatchNode& n, const char* key, float def);
    std::vector<int> collapsedLeft(const PatchNode& n, const ModuleSpec& s);
    std::vector<int> collapsedRight(const PatchNode& n, const ModuleSpec& s);
    int collapsedRows(const PatchNode& n, const ModuleSpec& s);
    juce::String inletName(const ModuleSpec& s, int port);
    float width(const std::string& kind);
    float defaultWidth(const PatchNode& n);
    float defaultReadoutHeight(const PatchNode& n);
    juce::Point<float> textSize(const PatchNode& n);
    float width(const PatchNode& n);
    float readoutHeight(const PatchNode& n);
    float padLaneHeight(const PatchNode& n);
    /// arrange: toolbar + ruler at the top of its display, then a lane per track; each track's ports sit by its lane
    constexpr float arrangeTop = 38, arrangeBottom = 36, arrangeLane = 26;
    constexpr int arrangeShown = 8;
    int arrangeTracks(const PatchNode& n);
    struct ArrangeView { int first, shown; float laneH; };
    ArrangeView arrangeView(const PatchNode& n);            // the tracks in view
    bool arrangeLaneVisible(const PatchNode& n, int lane);
    float arrangeLaneHeight(const PatchNode& n);
    float arrangePortY(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int lane, bool second);
    bool hasLaneOutlets(const std::string& kind);
    /// five braids: the voices' own ins and outs sit beside the faders, in the display's gutters (at every size)
    bool fiveBraidsCompact(const PatchNode& n);
    constexpr float fiveBraidsGutter = 14;
    float fiveBraidsPortY(int k);            // voice k's port, from the display's top: straight on under pitch / trig, L / R   // samplerack / drumsynth: L, R, then one outlet per drum-roll row   // rack / drumsynth: one drum-roll row (grows with the box)
    float readoutHeight(const std::string& kind);
    std::pair<bool, bool> resizable(const std::string& kind);
    bool hasReadout(const std::string& kind);
    struct Ports { std::vector<juce::String> ins, outs; };
    Ports ports(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    bool hasTriggerRow(const ModuleSpec& s);
    std::vector<int> rowParams(const ModuleSpec& s, const PatchNode& n);
    inline bool rowOutlets(const std::string& kind) { return kind == "div"; }
    inline int outletParam(const std::string& kind, int i) { return kind == "div" ? 3 + i : -1; }
    int portRows(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    /// tape: port i's height down the deck (from the display's top), inlets on the left, outlets on the right
    inline float tapePortY(int i) { return 14 + float(i) * 18; }
    bool sideDisplay(const std::string& kind);
    float bodyHeight(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    float portsHeight(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    float height(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    Pt inlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int i);
    Pt outlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int i);
    std::optional<float> paramRowY(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int param);
    std::optional<Pt> paramInlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int param);
    struct VisiblePort { Pt point; juce::String name; bool output; int port = -1; };
    std::vector<VisiblePort> visiblePorts(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw);
    std::optional<Pt> destination(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int port);
}

/// The cable curve (PatchCanvasView.swift addCable): leaves an outlet heading right, enters an inlet heading right.
void addCable(juce::Path& p, Pt a, Pt b, float scale);

/// Small drawn icons (NativeBoxes.swift Icons).
namespace Icons {
    void xmark(GC& g, Pt c, float size = 3, std::optional<juce::Colour> colour = std::nullopt);
    void dash(GC& g, Pt c);
    void chevron(GC& g, Pt c, bool up);
    void waveform(GC& g, Pt c);
    void trash(GC& g, Pt c);
    void eraser(GC& g, Pt c, bool on);   // the rolls' eraser: a tilted block, lit while it's on
    void resetArrow(GC& g, Pt c);
    void play(GC& g, Pt c, juce::Colour col);
    void pause(GC& g, Pt c, juce::Colour col);
    void stop(GC& g, Pt c, juce::Colour col);
}

void drawMeter(GC& g, Rect r, float level);
void drawGainReduction(GC& g, Rect r, float db);

/// Signature helpers (LiveView.swift LiveSig): fold values into one number, quantised.
namespace LiveSig {
    inline int64_t q(float v, float steps = 64) { return std::isfinite(v) ? int64_t(std::llround(std::clamp(v, -1e6f, 1e6f) * steps)) : 0; }
    inline void mix(int64_t& h, int64_t v) { h = int64_t(uint64_t(h) * 31u + uint64_t(v)); }
    int64_t floats(const float* p, int n);
    int64_t readouts(const DSPNode* node, int n, float steps = 128);
    int64_t patch(const PatchNode& n);
}

} // namespace pn
