#include "UIBase.h"
#include "ModulesFM.h"
#include <BinaryData.h>
#include <unordered_map>

namespace pn {

juce::PropertiesFile& settings() {
    static juce::PropertiesFile* f = [] {
        juce::PropertiesFile::Options o;
        o.applicationName = "polje nieuk";
        o.filenameSuffix = ".settings";
        o.folderName = "polje nieuk";
        o.osxLibrarySubFolder = "Application Support";
        return new juce::PropertiesFile(o);
    }();
    return *f;
}

// ---------------------------------------------------------------- custom colours

namespace CustomColours {
int version = 0;
static const char* names[] = { "background", "windows", "cables" };
const char* title(Slot s) { return s == background ? "background" : s == windows ? "windows" : (Theme::textMode() ? "lines" : "patch cords"); }
// each skin keeps its own colours (hud's are stored under its old name)
static juce::String key(Slot s) { return juce::String("colour.") + (Theme::skin == 2 ? "fairlight." : Theme::code() ? "terminal." : "") + (Theme::light ? "light." : "dark.") + names[s]; }
std::optional<juce::Colour> colour(Slot s) {
    // asked for constantly while drawing: read from the settings once per change (version)
    static int cachedFor = -1;
    static std::map<juce::String, std::optional<juce::Colour>> cache;
    if (cachedFor != version) { cache.clear(); cachedFor = version; }
    auto k = key(s);
    if (auto it = cache.find(k); it != cache.end()) return it->second;
    auto& slot = cache[k];
    auto v = settings().getValue(k);
    if (v.isEmpty()) return slot = std::nullopt;
    auto parts = juce::StringArray::fromTokens(v, ",", "");
    if (parts.size() != 4) return slot = std::nullopt;
    return slot = juce::Colour::fromFloatRGBA(parts[0].getFloatValue(), parts[1].getFloatValue(), parts[2].getFloatValue(), 1.0f);
}
void set(Slot s, std::optional<juce::Colour> c) {
    ++version;
    if (!c) { settings().removeValue(key(s)); return; }
    settings().setValue(key(s), juce::String(c->getFloatRed()) + "," + juce::String(c->getFloatGreen()) + "," + juce::String(c->getFloatBlue()) + ",1");
}
void resetAll() { for (auto s : { background, windows, cables }) set(s, std::nullopt); }
void schemeChanged() { ++version; }
bool anyCustom() { return colour(background) || colour(windows) || colour(cables); }
static double lum(juce::Colour c) { return 0.2126 * c.getFloatRed() + 0.7152 * c.getFloatGreen() + 0.0722 * c.getFloatBlue(); }
// terminal: the boxes are the windows colour (the background's when none is chosen), and everything on them comes
// from one ink - the "lines" colour (the cords' slot), or light / dark tones of the box when none is chosen
static std::optional<WindowPalette> terminalPalette() {
    auto bgC = colour(windows), lineC = colour(cables);
    if (!bgC) bgC = colour(background);
    if (!bgC && !lineC) return std::nullopt;
    auto box = bgC.value_or(Theme::defaultBox());
    bool isLight = lum(box) > 0.5;
    auto ink = lineC.value_or(isLight ? juce::Colours::black : juce::Colours::white);
    auto tone = [&](float a) { return box.interpolatedWith(ink, a); };
    return WindowPalette { isLight, tone(0), tone(0), tone(0.3f), tone(0.4f), tone(0.3f), tone(lineC ? 1.0f : 0.9f), tone(0.55f) };
}
std::optional<WindowPalette> windowPalette() {
    // over a background picture: see-through boxes (a light smoky tint, so the light ink reads on a bright picture
    // too — the Mac draws the ink as the picture in negative instead, which JUCE can't do cheaply)
    if (Theme::negative) {
        auto w = [](float a) { return juce::Colour::fromFloatRGBA(a, a, a, 1.0f); };
        return WindowPalette { false, juce::Colours::black.withAlpha(0.4f), juce::Colours::transparentBlack, w(0.3f), w(0.55f), w(0.3f), w(1), w(0.6f) };
    }
    if (Theme::textMode()) return terminalPalette();
    auto c = colour(windows);
    if (!c) return std::nullopt;
    bool isLight = lum(*c) > 0.5;
    float toward = isLight ? 0.0f : 1.0f;
    auto step = [&](float a) {
        return juce::Colour::fromFloatRGBA(c->getFloatRed() + (toward - c->getFloatRed()) * a, c->getFloatGreen() + (toward - c->getFloatGreen()) * a,
                                           c->getFloatBlue() + (toward - c->getFloatBlue()) * a, 1.0f);
    };
    return WindowPalette { isLight, step(0), step(0.07f), step(0.22f), step(0.24f), step(0.34f), step(0.9f), step(0.5f) };
}
std::optional<juce::Colour> defaultCable() {
    auto c = colour(background);
    if (!c) return std::nullopt;
    return lum(*c) > 0.5 ? Theme::white(0.35f) : Theme::white(0.62f);
}
std::optional<juce::Colour> gridDot() {
    auto c = colour(background);
    if (!c) return std::nullopt;
    return lum(*c) > 0.5 ? juce::Colours::black.withAlpha(0.12f) : juce::Colours::white.withAlpha(0.09f);
}
}

// ---------------------------------------------------------------- theme

namespace Theme {
bool light = false;
int skin = 1;
juce::uint32 phosphor = 0xFFC870;
double ink = 0.5;
bool negative = false;
const Phosphor phosphors[5] = { { "amber", 0xFFC870 }, { "green", 0x5CFF6A }, { "white", 0xE6EEFF }, { "blue", 0x6FD3FF }, { "red", 0xFF6A4A } };
using namespace CustomColours;
namespace {
struct TermPalette { juce::Colour bg, grid, box, row, fill, border, faint, text, dim, cable, bar, selected, keyword, function, variable, number, string, comment; };
juce::Colour rgb(juce::uint32 v) { return juce::Colour(0xff000000u | v); }
// terminal: a text-mode screen (htop, an old file manager) - white and greys on black, or ink on paper.
// hud: a phosphor screen in one colour of phosphor; every tone is the phosphor at some brightness.
const TermPalette& term() {
    static const TermPalette dark { rgb(0x000000), juce::Colours::transparentBlack, rgb(0x000000), rgb(0x000000), rgb(0x5A5A5A), rgb(0x6E6E6E),
                                    rgb(0x3A3A3A), rgb(0xE6E6E6), rgb(0x8E8E8E), rgb(0x9A9A9A), rgb(0x000000), rgb(0xFFFFFF),
                                    rgb(0xFFFFFF), rgb(0xFFFFFF), rgb(0xAAAAAA), rgb(0xE6E6E6), rgb(0xE6E6E6), rgb(0x6E6E6E) };
    static const TermPalette lite { rgb(0xF3F2EC), juce::Colours::transparentBlack, rgb(0xF3F2EC), rgb(0xF3F2EC), rgb(0xCBCBC5), rgb(0x8A8A85),
                                    rgb(0xC4C4BE), rgb(0x151515), rgb(0x606060), rgb(0x555555), rgb(0xF3F2EC), rgb(0x000000),
                                    rgb(0x000000), rgb(0x000000), rgb(0x4A4A4A), rgb(0x151515), rgb(0x151515), rgb(0x8A8A85) };
    static juce::uint32 hudFor = 0xFFFFFFFF;
    static TermPalette hud;
    if (skin == 2 && !negative) {
        if (hudFor != phosphor) {
            hudFor = phosphor;
            auto p = rgb(phosphor);
            auto at = [&](float a) { return juce::Colour::fromFloatRGBA(p.getFloatRed() * a, p.getFloatGreen() * a, p.getFloatBlue() * a, 1.0f); };
            auto toWhite = [&](float a) { return p.interpolatedWith(juce::Colours::white, a); };
            hud = { at(0.055f), p.withAlpha(0.22f), at(0.085f), at(0.085f), at(0.4f), at(0.6f), at(0.28f), at(1), at(0.7f), at(0.95f), at(0.055f),
                    toWhite(0.6f), toWhite(0.6f), toWhite(0.35f), at(0.78f), at(1), at(1), at(0.46f) };
        }
        return hud;
    }
    return light && !negative ? lite : dark;
}
bool looksLight() { return code() ? (skin == 1 && light) : light; }
}
juce::Colour defaultBg() { return code() ? term().bg : light ? white(0.94f) : juce::Colours::black; }
juce::Colour bg() { return colour(background).value_or(defaultBg()); }
juce::Colour gridDot() { if (auto d = CustomColours::gridDot()) return *d; if (code()) return term().grid; return light ? juce::Colours::black.withAlpha(0.10f) : juce::Colours::white.withAlpha(0.07f); }
bool boxIsLight() { if (auto w = windowPalette()) return w->isLight; return looksLight(); }
juce::Colour defaultBox() { return code() ? term().box : light ? white(0.995f) : white(0.055f); }
juce::Colour box() { if (auto w = windowPalette()) return w->box; return defaultBox(); }
static juce::Colour rawBorder() { if (auto w = windowPalette()) return w->border; return code() ? term().border : light ? white(0.72f) : white(0.24f); }
static juce::Colour rawText() { if (auto w = windowPalette()) return w->text; return code() ? term().text : light ? white(0.08f) : white(0.92f); }
static juce::Colour rawDim() { if (auto w = windowPalette()) return w->dim; return code() ? term().dim : light ? white(0.45f) : white(0.5f); }
static juce::Colour rawFaint() { if (auto w = windowPalette()) return w->faint; return code() ? term().faint : light ? white(0.72f) : white(0.3f); }
static juce::Colour rawFill() { if (auto w = windowPalette()) return w->fill; return code() ? term().fill : light ? white(0.78f) : white(0.24f); }
juce::Colour border() { return inked(rawBorder()); }
juce::Colour selected() {
    if (textMode()) if (auto w = windowPalette()) return w->text;
    if (code()) return term().selected;
    if (auto w = windowPalette()) return w->text;
    return light ? juce::Colours::black : juce::Colours::white;
}
juce::Colour text() { return inked(rawText()); }
juce::Colour dim() { return inked(rawDim()); }
juce::Colour faint() { return inked(rawFaint()); }
// terminal: rows are the box itself (a custom background's lighter row tone made the stripes differ from box to box)
juce::Colour row() { if (textMode()) return box(); if (auto w = windowPalette()) return w->row; return code() ? term().row : light ? white(0.91f) : white(0.1f); }
juce::Colour fill() { return inked(rawFill()); }
juce::Colour defaultCable() { if (auto d = CustomColours::defaultCable()) return *d; return code() ? term().cable : light ? white(0.4f) : white(0.55f); }
juce::Colour cable() { return inked(negative ? white(0.8f) : colour(cables).value_or(defaultCable())); }
juce::Colour bar() { if (auto w = windowPalette()) return w->box; return code() ? term().bar : light ? white(0.97f) : juce::Colours::black; }
juce::Colour inverse() { if (negative) return juce::Colours::black; if (auto w = windowPalette()) return w->box; return code() ? term().box : light ? juce::Colours::white : juce::Colours::black; }

// The contrast (colours panel): more pushes everything toward full ink - the terminal's lines colour when one is
// chosen, or black / white; less puts a ceiling on how far anything stands out from the box, so the brightest come
// down first and everything ends up equally quiet.
juce::Colour inked(juce::Colour c) {
    double k = ink - 0.5;
    if (std::abs(k) <= 0.005) return c;
    auto L = [](juce::Colour x) { return 0.2126 * x.getFloatRed() + 0.7152 * x.getFloatGreen() + 0.0722 * x.getFloatBlue(); };
    auto rawBox = box();
    juce::Colour to; double a;
    if (k > 0) {
        auto lines = textMode() && !negative ? colour(cables) : std::nullopt;
        to = lines ? *lines : (boxIsLight() ? juce::Colours::black : juce::Colours::white);
        a = std::min(k * 2, 1.0) * 0.9;
    } else {
        double full = std::abs((boxIsLight() ? 0.0 : 1.0) - L(rawBox));
        double cap = full * (1 - std::min(-k * 2, 1.0) * 0.8);
        double d = std::abs(L(c) - L(rawBox));
        to = rawBox; a = d > cap && d > 0.0001 ? 1 - cap / d : 0;
    }
    return c.interpolatedWith(to.withAlpha(c.getFloatAlpha()), (float) a).withAlpha(c.getFloatAlpha());
}

juce::String categoryTag(const std::string& c) {
    if (c == "I/O") return "i/o";
    if (c == "Clock") return "clk";
    if (c == "Sequencing") return "seq";
    if (c == "Loop & Grain") return "lg";
    if (c == "Instruments") return "ins";
    if (c == "Effects") return "fx";
    if (c == "Dynamics") return "dy";
    if (c == "Modulation") return "mod";
    if (c == "Utility") return "ut";
    return juce::String(c).toLowerCase().substring(0, 3);
}
static bool termInk() { return textMode() && windowPalette().has_value(); }
juce::Colour keyword() { return inked(termInk() ? windowPalette()->text : code() ? term().keyword : rawText()); }
juce::Colour function() { return inked(termInk() ? windowPalette()->text : code() ? term().function : rawText()); }
juce::Colour variable() { return inked(termInk() ? windowPalette()->dim : code() ? term().variable : rawDim()); }
juce::Colour number() { return inked(termInk() ? windowPalette()->text : code() ? term().number : rawText()); }
juce::Colour string() { return inked(termInk() ? windowPalette()->text : code() ? term().string : rawText()); }
juce::Colour comment() { return inked(termInk() ? windowPalette()->faint : code() ? term().comment : rawDim()); }
// terminal: a faint tint of the ink, not a dark band
juce::Colour shade() { if (textMode()) return text().withAlpha(boxIsLight() ? 0.035f : 0.045f); return boxIsLight() ? juce::Colours::black.withAlpha(0.06f) : juce::Colours::black.withAlpha(0.35f); }
juce::Colour note() { return code() ? text().withMultipliedAlpha(inkAlpha(0.5f)) : text(); }
// piano keys in every skin: the white keys the box's own colour (the windows colour), the black keys and the lines
// between them in the ink's greys
juce::Colour keyWhite() { return box(); }
juce::Colour keyBlack() { return text().withMultipliedAlpha(0.35f); }
juce::Colour keyWhiteLit() { return text().withMultipliedAlpha(0.55f); }
juce::Colour keyBlackLit() { return text().withMultipliedAlpha(0.8f); }
juce::Colour keyGap() { return faint().withMultipliedAlpha(0.55f); }
juce::Colour meterGreen() { return skin == 2 ? term().dim : textMode() ? fill() : juce::Colour::fromFloatRGBA(0.25f, 0.85f, 0.35f, 1.0f); }
juce::Colour meterYellow() { return skin == 2 ? term().text : textMode() ? dim() : juce::Colour::fromFloatRGBA(1.0f, 0.82f, 0.2f, 1.0f); }
juce::Colour meterRed() { return skin == 2 ? term().selected : juce::Colour::fromFloatRGBA(1.0f, 0.23f, 0.2f, 1.0f); }

static juce::String family() {
   #if JUCE_WINDOWS
    return "Consolas";
   #else
    return "Menlo";
   #endif
}
juce::Font mono(float size, bool bold) {
    // Menlo / Consolas run a touch larger than SF Mono at the same point size: match its width (0.6 em)
   #if JUCE_WINDOWS
    const float k = 1.09f;    // Consolas is 0.55 em wide
   #else
    const float k = 1.0f;     // Menlo is 0.6 em, like SF Mono
   #endif
    // looked up once per size: finding a font by name on every line of text was a large part of drawing
    static std::map<int, juce::Font> cache;
    int key = (int(std::round(size * 100)) * 2 + (bold ? 1 : 0)) * 2 + (code() ? 1 : 0);
    auto it = cache.find(key);
    if (it != cache.end()) return it->second;
    if (cache.size() > 400) cache.clear();
    if (code()) {   // Geist Mono (SIL OFL 1.1, Source/fonts), carried in the app: regular and semibold, 0.6 em wide like SF Mono
        static auto regular = juce::Typeface::createSystemTypefaceFor(BinaryData::GeistMonoRegular_ttf, BinaryData::GeistMonoRegular_ttfSize);
        static auto semibold = juce::Typeface::createSystemTypefaceFor(BinaryData::GeistMonoSemiBold_ttf, BinaryData::GeistMonoSemiBold_ttfSize);
        return cache.emplace(key, juce::Font(juce::FontOptions(bold ? semibold : regular).withPointHeight(size))).first->second;   // em = size, as on the Mac
    }
    return cache.emplace(key, juce::Font(juce::FontOptions(family(), size * k, bold ? juce::Font::bold : juce::Font::plain))).first->second;
}
}

// Shaping a line of text (finding fonts, laying out glyphs) costs far more than drawing it, and the same few
// hundred labels and numbers are drawn over and over: each is shaped once and kept.
struct ShapedLine { juce::GlyphArrangement glyphs; float width, ascent, height; };
struct CharGlyph { std::optional<juce::PositionedGlyph> glyph; float advance; };
static const CharGlyph& charGlyph(juce::juce_wchar ch, float size, bool bold) {
    static std::unordered_map<uint64_t, CharGlyph> cache;
    uint64_t key = (uint64_t(ch) << 32) | (uint64_t(int(std::round(size * 100))) << 2) | (Theme::code() ? 2u : 0u) | (bold ? 1u : 0u);
    auto it = cache.find(key);
    if (it != cache.end()) return it->second;
    auto f = Theme::mono(size, bold);
    auto str = juce::String::charToString(ch);
    juce::GlyphArrangement ga;
    ga.addLineOfText(f, str, 0, 0);
    CharGlyph c { std::nullopt, juce::GlyphArrangement::getStringWidth(f, str) };
    if (ga.getNumGlyphs() == 1) c.glyph = ga.getGlyph(0);
    return cache.emplace(key, std::move(c)).first->second;
}

static const ShapedLine& shaped(const juce::String& s, float size, bool bold) {
    static std::unordered_map<std::string, ShapedLine> cache;
    std::string key = std::to_string((int(std::round(size * 100)) * 2 + (bold ? 1 : 0)) * 2 + (Theme::code() ? 1 : 0)) + "|" + s.toStdString();
    auto it = cache.find(key);
    if (it != cache.end()) return it->second;
    if (cache.size() > 6000) cache.clear();
    auto f = Theme::mono(size, bold);
    ShapedLine l;
    // monospaced: a line is its characters side by side, each shaped once (no shaping per new number)
    float x = 0;
    for (auto p = s.getCharPointer(); !p.isEmpty();) {
        auto ch = p.getAndAdvance();
        auto& cg = charGlyph(ch, size, bold);
        if (cg.glyph) { auto g = *cg.glyph; g.moveBy(x, 0); l.glyphs.addGlyph(g); }
        x += cg.advance;
    }
    l.width = x;
    l.ascent = f.getAscent(); l.height = f.getAscent() + f.getDescent();
    return cache.emplace(key, std::move(l)).first->second;
}

float textWidth(const juce::String& s, float size, bool bold) {
    if (s.isEmpty()) return 0;
    return shaped(s, size, bold).width;
}

juce::String fitText(const juce::String& s, float size, float width, bool bold) {
    if (textWidth(s, size, bold) <= width) return s;
    juce::String t = s;
    while (t.length() > 1 && textWidth(t + juce::String::fromUTF8("\xe2\x80\xa6"), size, bold) > width) t = t.dropLastCharacters(1);
    return t + juce::String::fromUTF8("\xe2\x80\xa6");
}

// ---------------------------------------------------------------- GC

float GC::calm(float, float, float, float) {
    return 1.0f;            // zoomed out, everything keeps its full contrast (the fading was taken out)
}
juce::Colour GC::ink(juce::Colour c) const {
    float k = calm();
    if (k >= 0.999f) return c;
    // fainter, and the colour drains out too (a red record light goes grey from afar)
    float grey = 0.2126f * c.getFloatRed() + 0.7152f * c.getFloatGreen() + 0.0722f * c.getFloatBlue();
    float d = std::clamp((1 - k) / 0.6f, 0.0f, 1.0f);
    return juce::Colour::fromFloatRGBA(c.getFloatRed() + (grey - c.getFloatRed()) * d, c.getFloatGreen() + (grey - c.getFloatGreen()) * d,
                                       c.getFloatBlue() + (grey - c.getFloatBlue()) * d, c.getFloatAlpha() * k);
}

void GC::fill(const juce::Path& p, juce::Colour c) { g.setColour(ink(c)); g.fillPath(p); }

void GC::stroke(const juce::Path& p, juce::Colour c, float width, bool round, std::vector<float> dash) {
    g.setColour(ink(c));
    if (Theme::code()) { width = std::min(width, 1.0f); round = false; }   // the code skins: thin, hard-cornered lines
    width = std::max(width, 1 / ppp);                                     // never thinner than a screen pixel
    juce::PathStrokeType st(width, juce::PathStrokeType::curved, round ? juce::PathStrokeType::rounded : juce::PathStrokeType::butt);
    if (dash.empty()) { g.strokePath(p, st); return; }
    juce::Path d;
    st.createDashedStroke(d, p, dash.data(), int(dash.size()));
    g.fillPath(d);
}
void GC::strokeWide(const juce::Path& p, juce::Colour c, float width) {
    g.setColour(ink(c));
    g.strokePath(p, juce::PathStrokeType(std::max(width, 1 / ppp), juce::PathStrokeType::curved, juce::PathStrokeType::butt));
}
void GC::frame(Rect r, float pixels, juce::Colour c) {
    float w = std::max(pixels, 1.0f) / ppp;
    if (r.getWidth() <= 2 * w || r.getHeight() <= 2 * w) return;
    g.setColour(ink(c));
    g.fillRect(r.withHeight(w)); g.fillRect(r.withTop(r.getBottom() - w));
    g.fillRect(Rect(r.getX(), r.getY() + w, w, r.getHeight() - 2 * w)); g.fillRect(Rect(r.getRight() - w, r.getY() + w, w, r.getHeight() - 2 * w));
}

void GC::text(const juce::String& s0, Pt at, float size, juce::Colour c, bool bold, float ax, float ay) {
    if (s0.isEmpty()) return;
    auto s = Theme::code() ? s0.toUpperCase() : s0;     // the code skins write in capitals
    // too small to read (zoomed out): a faint line where the words are, instead of a speckle of letters
    if (Theme::code() && size * ppp < 5) {        // (code skins only: classic keeps its letters)
        float w = textWidth(s, size), h = std::max(size * 0.3f, 1 / ppp);
        g.setColour(ink(c).withMultipliedAlpha(0.35f));
        g.fillRect(Rect(at.x - ax * w, at.y - ay * size + size * 0.35f, w, h));
        return;
    }
    auto& l = shaped(s, size, bold);
    float x = at.x - ax * l.width, top = at.y - ay * l.height;
    // the words recede too when zoomed out, more gently than the marks
    float tk = calm(ppp, 0.35f, 0.3f, 0.9f);
    g.setColour(tk >= 0.999f ? c : c.withMultipliedAlpha(tk));
    l.glyphs.draw(g, juce::AffineTransform::translation(x, top + l.ascent));
}

void GC::fillGradient(Rect r, const std::vector<std::pair<juce::Colour, float>>& stops, float upTo) {
    Rect shown = r.withWidth(r.getWidth() * std::clamp(upTo, 0.0f, 1.0f));
    if (shown.getWidth() <= 0 || stops.empty()) return;
    juce::ColourGradient grad(ink(stops.front().first), r.getX(), r.getCentreY(), ink(stops.back().first), r.getRight(), r.getCentreY(), false);
    for (size_t i = 1; i + 1 < stops.size(); ++i) grad.addColour(stops[i].second, ink(stops[i].first));
    g.setGradientFill(grad);
    g.fillRect(shown);
}

// ---------------------------------------------------------------- layouts

namespace ControlsLayout { const std::vector<std::string> ranges = { "0…10 V", "±10 V", "0…5 V", "±5 V", "0…1 V" }; }

namespace BoxLayout {
std::map<juce::String, PortUsage> usage;
static const PortUsage& use(const juce::String& id) { static PortUsage none; auto it = usage.find(id); return it == usage.end() ? none : it->second; }

void rebuildUsage(const Patch& p) {
    usage.clear();
    for (auto& c : p.cables) { usage[c.toNode].ins.insert(c.toPort); usage[c.fromNode].outs.insert(c.fromPort); }
}

float param(const PatchNode& n, const char* key, float def) { auto it = n.params.find(key); return it == n.params.end() ? def : it->second; }

std::vector<int> collapsedLeft(const PatchNode& n, const ModuleSpec& s) {
    auto& used = use(n.id).ins;
    std::vector<int> r;
    for (int i = 0; i < int(s.inputs.size()); ++i) if (used.count(i)) r.push_back(i);
    for (int i : rowParams(s, n)) if (used.count(kParamPortBase + i)) r.push_back(kParamPortBase + i);
    for (int i = 0; i < int(s.params.size()); ++i) if (s.params[size_t(i)].isTrigger() && used.count(kParamPortBase + i)) r.push_back(kParamPortBase + i);
    return r;
}
std::vector<int> collapsedRight(const PatchNode& n, const ModuleSpec& s) {
    auto& used = use(n.id).outs;
    std::vector<int> r;
    for (int i = 0; i < int(s.outputs.size()); ++i) if (used.count(i)) r.push_back(i);
    return r;
}
int collapsedRows(const PatchNode& n, const ModuleSpec& s) { return int(std::max(collapsedLeft(n, s).size(), collapsedRight(n, s).size())); }
static float collapsedY(int k) { return header + 3 + float(k) * portRow + portRow / 2; }

juce::String inletName(const ModuleSpec& s, int port) {
    if (port >= kParamPortBase) { int i = port - kParamPortBase; return i < int(s.params.size()) ? juce::String(s.params[size_t(i)].name) : "?"; }
    return port < int(s.inputs.size()) ? juce::String(s.inputs[size_t(port)]) : "?";
}

float width(const std::string& k) {
    if (k == "in" || k == "out") return 132;
    if (k == "looper" || k == "sampler") return 300;
    if (k == "stretch") return 280;
    if (k == "peq") return 320;
    if (k == "keys") return 300;
    if (k == "seq") return 320;
    if (k == "turing") return 220;
    if (k == "roll" || k == "drums") return 410;
    if (k == "rack") return 480;
    if (k == "drumsynth") return 420;
    if (isFive(k)) return 320;
    if (k == "slider") return 200;
    if (k == "knob") return 240;
    if (k == "comp") return 240;
    if (k == "scope") return 320;
    if (k == "wave") return 300;
    if (k == "chord") return 220;
    if (k == "fm") return 300;
    if (k == "plugin") return 240;
    if (k == "arrange") return 680;
    if (k == "tape") return 300;
    return 186;
}
float defaultWidth(const PatchNode& n) {
    if (n.kind == "slider") return std::max(width(n.kind), float(ControlsLayout::count(param(n, "count", 2))) * 44 + 20 + sideOutletColumn);
    if (n.kind == "knob") return std::max(width(n.kind), float(std::min(ControlsLayout::count(param(n, "count", 2)), 4)) * 56 + 20 + sideOutletColumn);
    return width(n.kind);
}
float defaultReadoutHeight(const PatchNode& n) {
    if (n.kind == "knob" && ControlsLayout::count(param(n, "count", 2)) > 4) return readoutHeight(n.kind) * 2 - 10;
    if (n.kind == "arrange") return arrangeTop + float(std::min(arrangeTracks(n), arrangeShown)) * arrangeLane + arrangeBottom;
    return readoutHeight(n.kind);
}
Pt textSize(const PatchNode& n) {
    auto lines = juce::StringArray::fromLines(n.text.value_or("text"));
    int longest = 4;
    for (auto& l : lines) longest = std::max(longest, l.length());
    return { float(longest) * 7.3f + 14, float(std::max(lines.size(), 1)) * 15 + 8 };
}
float width(const PatchNode& n) {
    if (n.kind == "text") return textSize(n).x;
    float d = defaultWidth(n);
    if (!n.w || !std::isfinite(*n.w)) return d;
    return std::clamp(float(*n.w), d, 1600.0f);
}
bool hasLaneOutlets(const std::string& k) { return k == "rack" || k == "drumsynth"; }
int arrangeTracks(const PatchNode& n) { return std::clamp(int(std::lround(param(n, "tracks", 8))), 1, 32); }
ArrangeView arrangeView(const PatchNode& n) {
    int t = arrangeTracks(n);
    float avail = std::max(readoutHeight(n) - arrangeTop - arrangeBottom, 8.0f);
    int shown = std::min(t, std::max(1, int((avail + 0.5f) / arrangeLane)));
    int first = std::clamp(int(std::lround(param(n, "vscroll", 0))), 0, t - shown);
    return { first, shown, avail / float(shown) };
}
bool arrangeLaneVisible(const PatchNode& n, int lane) { auto v = arrangeView(n); return lane >= v.first && lane < v.first + v.shown; }
float arrangeLaneHeight(const PatchNode& n) { return arrangeView(n).laneH; }
float arrangePortY(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int lane, bool second) {
    // by its lane, or (scrolled out of view) on the top / bottom edge of the tracks
    auto v = arrangeView(n);
    float top = header + portsHeight(n, s, hw) + arrangeTop;
    int k = lane - v.first;
    if (k < 0) return top;
    if (k >= v.shown) return top + float(v.shown) * v.laneH;
    return top + float(k) * v.laneH + v.laneH * (second ? 0.7f : 0.3f);
}
float padLaneHeight(const PatchNode& n) {
    bool rack = n.kind == "rack";
    float base = rack ? 9.0f : 14.0f, lanes = rack ? 16.0f : 4.0f;
    return base + std::max(readoutHeight(n) - defaultReadoutHeight(n), 0.0f) / lanes;
}
float readoutHeight(const PatchNode& n) {
    float d = defaultReadoutHeight(n);
    if (d <= 0 || !n.dh || !std::isfinite(*n.dh)) return d;
    return std::clamp(float(*n.dh), d, 1200.0f);
}
std::pair<bool, bool> resizable(const std::string& k) { return { k != "in" && k != "out", readoutHeight(k) > 0 }; }
bool hasReadout(const std::string& k) {
    static const std::set<std::string> s { "clock", "looper", "grain", "rec", "comp", "limit", "repeat", "gain", "mix", "sampler", "stretch", "peq",
        "keys", "seq", "turing", "roll", "drums", "slider", "knob", "lfo", "rack", "drumsynth", "scope", "wave", "chord", "fm", "plugin", "midi", "arrange", "smix", "tape", "fivebraids", "fiveplaits" };
    return s.count(k) > 0;
}
float readoutHeight(const std::string& k) {
    if (k == "rec") return 48 + 12 * 15 + 2;  // REC / time, "open file location", the 12 newest recordings
    if (k == "arrange") return 38 + 8 * 26 + 36;   // toolbar, ruler, 8 lanes, scrollbar + clip strip
    if (k == "fm") return 104;
    if (k == "midi") return 48;              // in device, out device
    if (k == "plugin") return 104;            // name + edit, what it is, what each knob moves                // voice name, operators, the selected one's envelope
    if (k == "looper" || k == "stretch") return 104;
    if (k == "tape") return 150;
    if (k == "sampler") return 122;
    if (k == "peq") return 150;
    if (k == "keys") return 72;
    if (k == "seq") return 100;
    if (k == "turing") return 74;
    if (k == "roll") return 168 + 34;          // the grid, then the velocity lane
    if (k == "drums") return 8 * portRow + 6;
    if (k == "slider") return 180;
    if (k == "knob") return 100;
    if (k == "rack") return 16 * 9 + 8 + 4 * 42 + 3 * 4 + 8;
    if (k == "drumsynth") return 4 * 14 + 8 + 42 + 8;
    if (k == "comp") return 92;
    if (k == "lfo") return 56;
    if (k == "clock") return 40;
    if (k == "scope") return 160;
    if (k == "wave") return 170;
    if (isFive(k)) return 22 + 28 + 90 + 16 + 26 + 4 + 36;   // chord name, the voice numbers, faders, switches, edit one / all
    if (k == "chord") return 58;
    return hasReadout(k) ? readout : 0;
}

static std::vector<juce::String> strs(const std::vector<std::string>& v, size_t n) {
    std::vector<juce::String> r;
    for (size_t i = 0; i < std::min(n, v.size()); ++i) r.push_back(juce::String::fromUTF8(v[i].c_str()));
    return r;
}

Ports ports(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    if (n.kind == "in") {
        auto& o = use(n.id).outs;
        int used = o.empty() ? 0 : *o.rbegin() + 1;
        return { {}, strs(s.outputs, size_t(std::max({ hw.inputs, used, 1 }))) };
    }
    if (n.kind == "out") {
        int used = 0;
        for (int p : use(n.id).ins) if (p < kParamPortBase) used = std::max(used, p + 1);
        return { strs(s.inputs, size_t(std::max({ hw.outputs, used, 1 }))), {} };
    }
    if (n.kind == "mix") return { strs(s.inputs, size_t(MixerLayout::channels(param(n, "chans", 1)))), strs(s.outputs, 99) };
    if (n.kind == "smix") return { strs(s.inputs, size_t(2 * MixerLayout::channels(param(n, "chans", 1)))), strs(s.outputs, 99) };
    if (n.kind == "arrange") { int t = arrangeTracks(n); return { strs(s.inputs, size_t(2 * t)), strs(s.outputs, size_t(3 + 2 * t)) }; }
    if (n.kind == "div") {
        std::vector<juce::String> outs;
        for (int k = 0; k < int(s.outputs.size()); ++k) {
            float v = param(n, ("d" + std::to_string(k + 1)).c_str(), float(k + 1));
            outs.push_back(juce::String::fromUTF8("\xc3\xb7") + juce::String(std::isfinite(v) ? int(std::round(v)) : k + 1));
        }
        return { strs(s.inputs, 99), outs };
    }
    if (n.kind == "slider" || n.kind == "knob") {
        auto& o = use(n.id).outs;
        int used = o.empty() ? 0 : *o.rbegin() + 1;
        return { {}, strs(s.outputs, size_t(std::max(ControlsLayout::count(param(n, "count", 2)), used))) };
    }
    return { strs(s.inputs, 99), strs(s.outputs, 99) };
}

// five braids: its voices' triggers / switches live in the display, under each voice
bool hasTriggerRow(const ModuleSpec& s) { if (isFive(s.kind)) return false; for (auto& p : s.params) if (p.isTrigger()) return true; return false; }

std::vector<int> rowParams(const ModuleSpec& s, const PatchNode& n) {
    std::vector<int> all;
    for (int i = 0; i < int(s.params.size()); ++i) if (!s.params[size_t(i)].isTrigger()) all.push_back(i);
    // roll: where its view sits is set by the scrollbar beside the grid, not a row
    if (s.kind == "roll") all.erase(std::remove_if(all.begin(), all.end(), [&](int i) { return s.params[size_t(i)].key == "low"; }), all.end());
    // tape: the mode first, then what that mode needs (reels: loop at the end; tape loop: its length)
    if (s.kind == "tape") {
        bool loopMode = param(n, "mode", 0) > 0.5f, synced = std::round(param(n, "sync", 3)) > 0;
        std::vector<std::string> order { "mode" };
        if (loopMode) { order.push_back("sync"); if (!synced) order.push_back("ltime"); order.push_back("keep"); }
        std::set<std::string> hide = loopMode ? std::set<std::string> { "loop" } : std::set<std::string> { "sync", "ltime" };
        std::vector<int> first, rest;
        for (auto& k : order) for (int i : all) if (s.params[size_t(i)].key == k) first.push_back(i);
        for (int i : all) if (std::find(first.begin(), first.end(), i) == first.end() && !hide.count(s.params[size_t(i)].key)) rest.push_back(i);
        all = first; all.insert(all.end(), rest.begin(), rest.end());
    }
    auto findKey = [&](const char* key) { for (size_t a = 0; a < all.size(); ++a) if (s.params[size_t(all[a])].key == key) return int(a); return -1; };
    if (int a = findKey("algo"); a >= 0) { int v = all[size_t(a)]; all.erase(all.begin() + a); all.insert(all.begin(), v); }
    if (int a = findKey("voices"); a >= 0) { int v = all[size_t(a)]; all.erase(all.begin() + a); all.insert(all.begin() + std::min(1, int(all.size())), v); }
    if (int a = findKey("attack"); a >= 0 && s.paramIndex("decay") >= 0) {
        int v = all[size_t(a)]; all.erase(all.begin() + a);
        int d = findKey("decay");
        if (d >= 0) all.insert(all.begin() + d, v); else all.push_back(v);
    }
    auto& patched = use(n.id).ins;
    if (s.kind == "mix" || s.kind == "smix") {
        int ch = MixerLayout::channels(param(n, "chans", 1));
        bool showPans = param(n, "pans", 0) > 0.5f;
        std::vector<int> r { 0 };
        for (int k = 0; k < ch; ++k) r.push_back(1 + 2 * k);
        r.push_back(MixerLayout::masterIndex); r.push_back(MixerLayout::showPansIndex);
        for (int k = 0; k < ch; ++k) if (showPans || patched.count(kParamPortBase + 2 + 2 * k)) r.push_back(2 + 2 * k);
        return r;
    }
    if (s.kind == "fm") {
        // the main rows, then the selected operator's (the rest still play: a sysex voice sets them)
        int sel = std::clamp(int(std::round(param(n, "sel", 0))), 0, FMLayout::ops - 1);
        int b = FMLayout::base(sel);
        std::vector<int> r(FMLayout::shownGlobals.begin(), FMLayout::shownGlobals.end());
        for (int f : FMLayout::shownOp) r.push_back(b + f);
        auto patched = usage.count(n.id) ? usage[n.id].ins : std::set<int>();
        for (int i : all) if (std::find(r.begin(), r.end(), i) == r.end() && patched.count(kParamPortBase + i)) r.push_back(i);
        return r;
    }
    if (s.kind == "rack" || s.kind == "drumsynth") {
        bool rack = s.kind == "rack";
        int globals = rack ? RackLayout::globals : DrumSynthLayout::globals;
        int count = rack ? RackLayout::pads : DrumSynthLayout::voices, shown = rack ? 5 : DrumSynthLayout::shown;
        int sel = std::clamp(int(std::round(param(n, "sel", 0))), 0, count - 1);
        int b = rack ? RackLayout::base(sel) : DrumSynthLayout::base(sel);
        std::vector<int> r;
        for (int k = 0; k < globals; ++k) r.push_back(k);
        for (int k = b; k < b + shown; ++k) r.push_back(k);
        for (int i : all) if (i >= globals && !(i >= b && i < b + shown) && patched.count(kParamPortBase + i)) r.push_back(i);
        return r;
    }
    if (isFive(s.kind)) {
        // the shared rows, then the selected voice's (the faders show one setting of all five)
        int sel = std::clamp(int(std::round(param(n, "sel", 0))), 0, FiveBraidsLayout::voices - 1);
        int b = FiveBraidsLayout::base(sel), g = FiveBraidsLayout::globals, pv = FiveBraidsLayout::perVoice;
        std::vector<int> r;
        int oct = FiveBraidsLayout::octIndex < int(s.params.size()) ? FiveBraidsLayout::octIndex : -1;
        for (int k = 0; k < g; ++k) r.push_back(k);
        if (oct >= 0) r.push_back(oct);                       // the octave sits with the shared rows
        for (int k = b; k < b + pv; ++k) r.push_back(k);
        for (int i : all) if (i >= g && !(i >= b && i < b + pv) && i != oct && patched.count(kParamPortBase + i)) r.push_back(i);
        return r;
    }
    if (s.kind == "slider" || s.kind == "knob") {
        std::vector<int> r;
        for (int i : all) if (i < 3 || patched.count(kParamPortBase + i)) r.push_back(i);
        return r;
    }
    if (s.kind != "peq") return all;
    int bands = ParametricEQ::bandCount(param(n, "bands", 0));
    std::vector<int> r;
    for (int i : all) if (i < 2 || (i - 2) / 3 < bands) r.push_back(i);
    return r;
}

bool fiveBraidsCompact(const PatchNode& n) { return isFive(n.kind) && !n.collapsed; }
float fiveBraidsPortY(int k) { return float(k) * portRow + portRow / 2 - 3; }   // straight on under pitch / trig, L / R

int portRows(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    auto p = ports(n, s, hw);
    if (hasLaneOutlets(n.kind)) return std::max(int(p.ins.size()), 2);     // the pad / voice outlets sit beside the drum roll's rows
    if (fiveBraidsCompact(n)) return 2;                                      // pitch / trig, L / R: the voices' own sit beside the faders
    if (n.kind == "arrange") return 3;                                       // mix L / R, multi; the tracks' ports sit by their lanes
    if (n.kind == "tape") return 0;                                          // its ports sit down the deck's sides
    if (n.kind == "slider" || n.kind == "knob") return int(p.outs.size()) + 1; // the controls' outlets, then multi
    return rowOutlets(n.kind) ? int(p.ins.size()) : int(std::max(p.ins.size(), p.outs.size()));
}
bool sideDisplay(const std::string& k) { return k == "slider" || k == "knob" || k == "drums" || k == "roll"; }
float portsHeight(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    int r = portRows(n, s, hw);
    return r > 0 ? float(r) * portRow + 6 : 0;
}
float bodyHeight(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    return sideDisplay(n.kind) ? std::max(portsHeight(n, s, hw), readoutHeight(n) + 6) : portsHeight(n, s, hw) + readoutHeight(n);
}
float height(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    if (n.kind == "text") return textSize(n).y;
    if (n.collapsed) {
        int r = collapsedRows(n, s);
        float display = readoutHeight(n);
        return header + (r > 0 ? float(r) * portRow + 6 : 0) + (display > 0 ? display + 6 : 0);
    }
    // samplerack / drumsynth: room for the most any pad's selection shows, so picking another pad doesn't resize the box
    int rows = int(rowParams(s, n).size());
    if (s.kind == "rack" || s.kind == "drumsynth" || isFive(s.kind)) {
        auto m = n;
        for (int k = 0; k < (s.kind == "rack" ? RackLayout::pads : isFive(s.kind) ? FiveBraidsLayout::voices : DrumSynthLayout::voices); ++k) { m.params["sel"] = float(k); rows = std::max(rows, int(rowParams(s, m).size())); }
    }
    rows += hasTriggerRow(s) ? 1 : 0;
    return header + bodyHeight(n, s, hw) + (rows > 0 ? float(rows) * row + 4 : 0) + 4;
}
Pt inlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int i) {
    float y = header + 3 + float(i) * portRow + portRow / 2;
    if (n.kind == "arrange" && !n.collapsed) y = arrangePortY(n, s, hw, i / 2, i % 2 == 1);
    if (n.kind == "tape" && !n.collapsed) y = header + tapePortY(i);
    if (fiveBraidsCompact(n) && i >= 2) y = header + portsHeight(n, s, hw) + fiveBraidsPortY(i - 2);
    if (n.collapsed) {
        auto l = collapsedLeft(n, s);
        auto it = std::find(l.begin(), l.end(), i);
        y = it == l.end() ? header / 2 : collapsedY(int(it - l.begin()));
    }
    return { float(n.x), float(n.y) + y };
}
Pt outlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int i) {
    float y = header + 3 + float(i) * portRow + portRow / 2;
    if (n.kind == "tape" && !n.collapsed) y = header + tapePortY(i);
    if (!n.collapsed) { int pi = outletParam(n.kind, i); if (pi >= 0) if (auto ry = paramRowY(n, s, hw, pi)) y = *ry; }
    if (!n.collapsed && hasLaneOutlets(n.kind) && i >= 2)    // rack: pad k's outlet is level with its row in the drum roll
        y = header + portsHeight(n, s, hw) + 4 + (float(i - 2) + 0.5f) * padLaneHeight(n);
    if (fiveBraidsCompact(n) && i >= 2) y = header + portsHeight(n, s, hw) + fiveBraidsPortY(i - 2);
    if (!n.collapsed && n.kind == "arrange" && i >= 3) y = arrangePortY(n, s, hw, (i - 3) / 2, (i - 3) % 2 == 1);
    if (!n.collapsed && (n.kind == "slider" || n.kind == "knob") && i == 8) y = header + 3 + float(ports(n, s, hw).outs.size()) * portRow + portRow / 2;
    if (n.collapsed) {
        auto r = collapsedRight(n, s);
        auto it = std::find(r.begin(), r.end(), i);
        y = it == r.end() ? header / 2 : collapsedY(int(it - r.begin()));
    }
    return { float(n.x) + width(n), float(n.y) + y };
}
std::optional<float> paramRowY(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int p) {
    if (n.collapsed) {
        auto l = collapsedLeft(n, s);
        auto it = std::find(l.begin(), l.end(), kParamPortBase + p);
        return it == l.end() ? header / 2 : collapsedY(int(it - l.begin()));
    }
    auto rp = rowParams(s, n);
    auto it = std::find(rp.begin(), rp.end(), p);
    if (it == rp.end()) return std::nullopt;
    int k2 = int(it - rp.begin()) + (hasTriggerRow(s) ? 1 : 0);
    return header + bodyHeight(n, s, hw) + 2 + float(k2) * row + (row - 3) / 2;
}
std::optional<Pt> paramInlet(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int p) {
    auto y = paramRowY(n, s, hw, p);
    if (!y) return std::nullopt;
    return Pt { float(n.x), float(n.y) + *y };
}
std::vector<VisiblePort> visiblePorts(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw) {
    std::vector<VisiblePort> r;
    auto p = ports(n, s, hw);
    if (n.collapsed) {
        for (int k : collapsedLeft(n, s)) if (auto pt = destination(n, s, hw, k)) r.push_back({ *pt, inletName(s, k), false, k });
        for (int k : collapsedRight(n, s)) r.push_back({ outlet(n, s, hw, k), juce::String::fromUTF8(s.outputs[size_t(k)].c_str()), true, k });
    } else {
        for (int k = 0; k < int(p.ins.size()); ++k) r.push_back({ inlet(n, s, hw, k), p.ins[size_t(k)], false, k });
        for (int k = 0; k < int(p.outs.size()); ++k) r.push_back({ outlet(n, s, hw, k), p.outs[size_t(k)], true, k });
        for (int k : rowParams(s, n)) if (auto pt = paramInlet(n, s, hw, k)) r.push_back({ *pt, juce::String::fromUTF8(s.params[size_t(k)].name.c_str()), false, kParamPortBase + k });
    }
    return r;
}
std::optional<Pt> destination(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw, int port) {
    if (port >= kParamPortBase) return paramInlet(n, s, hw, port - kParamPortBase);
    if (port >= int(ports(n, s, hw).ins.size())) return std::nullopt;
    return inlet(n, s, hw, port);
}
}

void addCable(juce::Path& p, Pt a, Pt b, float scale) {
    p.startNewSubPath(a);
    float d = std::min(140 * scale, std::max(30 * scale, std::abs(b.x - a.x) * 0.45f + std::abs(b.y - a.y) * 0.15f));
    p.cubicTo(a.x + d, a.y, b.x - d, b.y, b.x, b.y);
}

// ---------------------------------------------------------------- icons

namespace Icons {
void xmark(GC& g, Pt c, float s, std::optional<juce::Colour> colour) {
    juce::Path p;
    p.startNewSubPath(c.x - s, c.y - s); p.lineTo(c.x + s, c.y + s);
    p.startNewSubPath(c.x + s, c.y - s); p.lineTo(c.x - s, c.y + s);
    g.stroke(p, colour.value_or(Theme::dim()), 1.4f, true);
}
void dash(GC& g, Pt c) {      // collapse / expand a box
    juce::Path p; p.startNewSubPath(c.x - 3.5f, c.y); p.lineTo(c.x + 3.5f, c.y);
    g.stroke(p, Theme::dim(), 1.4f, true);
}
void chevron(GC& g, Pt c, bool up) {
    juce::Path p; float d = up ? -1.0f : 1.0f;
    p.startNewSubPath(c.x - 3.5f, c.y - 1.75f * d); p.lineTo(c.x, c.y + 1.75f * d); p.lineTo(c.x + 3.5f, c.y - 1.75f * d);
    g.stroke(p, Theme::dim(), 1.4f, true);
}
void waveform(GC& g, Pt c) {
    juce::Path p; const float hs[] = { 2, 5, 3.5f, 6, 2.5f };
    for (int k = 0; k < 5; ++k) { float x = c.x - 4 + float(k) * 2; p.startNewSubPath(x, c.y - hs[k] / 2); p.lineTo(x, c.y + hs[k] / 2); }
    g.stroke(p, Theme::dim(), 1.1f, true);
}
void eraser(GC& g, Pt c, bool on) {
    if (on) g.fill(Rect(c.x - 7, c.y - 7, 14, 14), Theme::text());
    juce::Path p;
    p.startNewSubPath(c.x - 4, c.y + 1); p.lineTo(c.x + 1, c.y - 4); p.lineTo(c.x + 4, c.y - 1); p.lineTo(c.x - 1, c.y + 4); p.closeSubPath();
    p.startNewSubPath(c.x - 1.5f, c.y - 1.5f); p.lineTo(c.x + 1.5f, c.y + 1.5f);
    p.startNewSubPath(c.x - 1, c.y + 4); p.lineTo(c.x + 4, c.y + 4);
    g.stroke(p, on ? Theme::inverse() : Theme::dim(), 1, true);
}
void trash(GC& g, Pt c) {
    juce::Path p;
    p.startNewSubPath(c.x - 3.5f, c.y - 2.5f); p.lineTo(c.x + 3.5f, c.y - 2.5f);
    p.startNewSubPath(c.x - 1, c.y - 3.5f); p.lineTo(c.x + 1, c.y - 3.5f);
    p.addRectangle(c.x - 2.5f, c.y - 2.5f, 5, 6);
    g.stroke(p, Theme::dim(), 1, true);
}
void resetArrow(GC& g, Pt c) {   // reset automation: the same ↺ as the colours panel's reset buttons
    g.text(juce::String::fromUTF8("\xe2\x86\xba"), c, 12, Theme::dim());
}
void play(GC& g, Pt c, juce::Colour col) {
    juce::Path p; p.addTriangle(c.x - 2.5f, c.y - 3.5f, c.x + 3.5f, c.y, c.x - 2.5f, c.y + 3.5f);
    g.fill(p, col);
}
void pause(GC& g, Pt c, juce::Colour col) { g.fill(Rect(c.x - 3, c.y - 3.5f, 2, 7), col); g.fill(Rect(c.x + 1, c.y - 3.5f, 2, 7), col); }
void stop(GC& g, Pt c, juce::Colour col) { g.fill(Rect(c.x - 3, c.y - 3, 6, 6), col); }
}

void drawMeter(GC& g, Rect r, float level) {
    float db = 20 * std::log10(std::max(fin(level), 1e-5f));
    float f = std::clamp((db + 60) / 60, 0.0f, 1.0f);
    g.fill(r, Theme::row());
    g.fillGradient(r, { { Theme::meterGreen(), 0 }, { Theme::meterGreen(), 0.7f }, { Theme::meterYellow(), 0.88f }, { Theme::meterRed(), 1 } }, f);
}

void drawGainReduction(GC& g, Rect r, float db) {
    g.fill(r, Theme::row());
    float w = r.getWidth() * std::clamp(db / 24, 0.0f, 1.0f);
    g.fill(Rect(r.getRight() - w, r.getY(), w, r.getHeight()), Theme::meterYellow());
}

namespace LiveSig {
int64_t floats(const float* p, int n) {
    uint64_t h = uint64_t(n);
    for (int i = 0; i < n; ++i) { uint32_t b; std::memcpy(&b, &p[i], 4); h = h * 1000003u + b; }
    return int64_t(h);
}
int64_t readouts(const DSPNode* node, int n, float steps) {
    if (!node) return 0;
    int64_t h = 0;
    for (int i = 0; i < std::min(n, kReadoutCount); ++i) mix(h, q(node->readouts[size_t(i)], steps));
    return h;
}
int64_t patch(const PatchNode& n) {
    uint64_t h = 0;
    std::hash<std::string> hs;
    for (auto& [k, v] : n.params) { uint32_t b; std::memcpy(&b, &v, 4); h += uint64_t(hs(k)) ^ (uint64_t(b) * 2654435761u); }
    for (auto& [k, v] : n.data) {
        h += uint64_t(hs(k)) ^ uint64_t(v.size()) * 40503u;
        for (size_t i = 0; i < std::min<size_t>(v.size(), 600); ++i) { uint32_t b; std::memcpy(&b, &v[i], 4); h = h * 31u + b; }
    }
    int64_t r = int64_t(h);
    mix(r, int64_t(n.w.value_or(0) * 8)); mix(r, int64_t(n.dh.value_or(0) * 8)); mix(r, n.collapsed ? 1 : 0);
    return r;
}
}

} // namespace pn
