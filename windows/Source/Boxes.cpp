#include "Boxes.h"

namespace pn {

BoxGeo::BoxGeo(const PatchNode& n, const ModuleSpec& s, const HardwareCounts& hw_, bool selected, AppModel& m)
    : node(&n), spec(&s), hw(hw_) {
    w = BoxLayout::width(n); h = BoxLayout::height(n, s, hw);
    if (s.bypass() != BypassMode::none) buttons.push_back({ bypass, Rect(6, 2, 18, 18) });
    std::vector<std::pair<Button, float>> right { { close, 18 }, { collapse, 18 } };   // the cross always, at the very right
    if (dynamic_cast<SampleBufferNode*>(m.node(n.id))) right.push_back({ audioMenu, 18 });
    if (m.canAutomate(s) && !n.collapsed) {
        if (m.hasAutomation(n)) right.push_back({ resetAuto, 15 });
        right.push_back({ autoRec, 15 });
    }
    if (AppModel::patternKinds.count(n.kind) && !n.collapsed) { right.push_back({ clearPattern, 15 }); right.push_back({ eraser, 15 }); }
    float x = w - 4, leftmost = x;
    for (size_t k = 0; k < right.size(); ++k) {
        if (k > 0) x -= 6;
        x -= right[k].second;
        buttons.push_back({ right[k].first, Rect(x, 2, right[k].second, 18) });
        leftmost = x;
    }
    float tx = s.bypass() != BypassMode::none ? 30.0f : 10.0f;
    titleRect = Rect(tx, 0, std::max(leftmost - 6 - tx, 0.0f), BoxLayout::header);
}

std::optional<Rect> BoxGeo::portRows() const {
    int r = node->collapsed ? BoxLayout::collapsedRows(*node, *spec) : BoxLayout::portRows(*node, *spec, hw);
    if (r <= 0) return std::nullopt;
    return Rect(0, BoxLayout::header, w, float(r) * BoxLayout::portRow + 6);
}

std::optional<Rect> BoxGeo::display() const {
    float dh = BoxLayout::readoutHeight(*node);
    if (!BoxLayout::hasReadout(spec->kind) || dh <= 0) return std::nullopt;
    if (node->collapsed) {
        int r = BoxLayout::collapsedRows(*node, *spec);
        return Rect(10, BoxLayout::header + (r > 0 ? float(r) * BoxLayout::portRow + 6 : 0), w - 20, dh);
    }
    if (BoxLayout::sideDisplay(spec->kind)) return Rect(10, BoxLayout::header, std::max(w - 20 - BoxLayout::sideOutletColumn, 10.0f), dh);
    return Rect(10, BoxLayout::header + BoxLayout::portsHeight(*node, *spec, hw), w - 20, dh);
}

float BoxGeo::paramsTop() const { return BoxLayout::header + BoxLayout::bodyHeight(*node, *spec, hw) + 2; }

std::vector<std::pair<int, Rect>> BoxGeo::mixButtons() const {
    if (spec->kind != "smix" || node->collapsed) return {};
    auto p = BoxLayout::ports(*node, *spec, hw);
    std::vector<std::pair<int, Rect>> out;
    int n = MixerLayout::channels(BoxLayout::param(*node, "chans", 1));
    for (int k = 0; k < n && 2 * k + 1 < int(p.ins.size()); ++k) {
        float y = BoxLayout::header + 3 + float(2 * k + 1) * BoxLayout::portRow + BoxLayout::portRow / 2;
        float x = 10 + textWidth(p.ins[size_t(2 * k + 1)], 9) + 8;
        out.push_back({ MixerLayout::muteBase + k, Rect(x, y - 6, 15, 12) });
        out.push_back({ MixerLayout::soloBase + k, Rect(x + 18, y - 6, 15, 12) });
    }
    return out;
}

std::vector<std::pair<int, Rect>> BoxGeo::triggers() const {
    if (node->collapsed || !BoxLayout::hasTriggerRow(*spec)) return {};
    std::vector<int> t;
    for (int i = 0; i < int(spec->params.size()); ++i) if (spec->params[size_t(i)].isTrigger()) t.push_back(i);
    if (t.empty()) return {};
    float full = w - 16, gap = 4, bw = (full - gap * float(t.size() - 1)) / float(t.size());
    std::vector<std::pair<int, Rect>> r;
    for (size_t k = 0; k < t.size(); ++k) r.push_back({ t[k], Rect(8 + float(k) * (bw + gap), paramsTop(), bw, BoxLayout::row - 3) });
    return r;
}

std::vector<std::pair<int, Rect>> BoxGeo::rows() const {
    if (node->collapsed) return {};
    int off = BoxLayout::hasTriggerRow(*spec) ? 1 : 0;
    auto rp = BoxLayout::rowParams(*spec, *node);
    std::vector<std::pair<int, Rect>> r;
    for (size_t k = 0; k < rp.size(); ++k) r.push_back({ rp[k], Rect(8, paramsTop() + float(int(k) + off) * BoxLayout::row, w - 16, BoxLayout::row - 3) });
    return r;
}

std::optional<Rect> BoxGeo::grip() const {
    if (node->collapsed) return std::nullopt;
    auto can = BoxLayout::resizable(node->kind);
    if (!can.first && !can.second) return std::nullopt;
    return Rect(w - 22, h - 22, 22, 22);
}

std::vector<BoxGeo::Port> BoxGeo::ports() const {
    std::vector<Port> r;
    auto& n = *node; auto& s = *spec;
    float ny = float(n.y);
    if (n.collapsed) {
        for (int i : BoxLayout::collapsedLeft(n, s)) {
            if (i >= kParamPortBase) { if (auto y = BoxLayout::paramRowY(n, s, hw, i - kParamPortBase)) r.push_back({ i, false, { 0, *y }, BoxLayout::paramPort }); }
            else r.push_back({ i, false, { 0, BoxLayout::inlet(n, s, hw, i).y - ny }, BoxLayout::port });
        }
        for (int i : BoxLayout::collapsedRight(n, s)) r.push_back({ i, true, { w, BoxLayout::outlet(n, s, hw, i).y - ny }, BoxLayout::port });
        return r;
    }
    auto p = BoxLayout::ports(n, s, hw);
    float laneSize = n.kind == "arrange" ? std::min(BoxLayout::port, BoxLayout::arrangeLaneHeight(n) * 0.4f - 1) : BoxLayout::port;
    for (int i = 0; i < int(p.ins.size()); ++i) {
        if (n.kind == "arrange" && !BoxLayout::arrangeLaneVisible(n, i / 2)) continue;      // scrolled out of view
        r.push_back({ i, false, { 0, BoxLayout::inlet(n, s, hw, i).y - ny }, laneSize });
    }
    for (int i = 0; i < int(p.outs.size()); ++i) {
        if (n.kind == "arrange" && i >= 3 && !BoxLayout::arrangeLaneVisible(n, (i - 3) / 2)) continue;
        // rack pad outlets sit one per drum-roll row: a little smaller, so they don't touch
        float size = BoxLayout::hasLaneOutlets(n.kind) && i >= 2 ? std::min(BoxLayout::port, BoxLayout::padLaneHeight(n) - 3)
                   : (n.kind == "arrange" && i >= 3 ? laneSize : BoxLayout::port);
        r.push_back({ i, true, { w, BoxLayout::outlet(n, s, hw, i).y - ny }, size });
    }
    if (n.kind == "slider" || n.kind == "knob") r.push_back({ 8, true, { w, BoxLayout::outlet(n, s, hw, 8).y - ny }, BoxLayout::port });   // multi
    for (int i : BoxLayout::rowParams(s, n)) if (auto y = BoxLayout::paramRowY(n, s, hw, i)) r.push_back({ kParamPortBase + i, false, { 0, *y }, BoxLayout::paramPort });
    return r;
}

std::optional<BoxGeo::Port> BoxGeo::port(Pt p) const {
    std::optional<Port> best; float bd = INFINITY;
    for (auto& q : ports()) {
        if (std::abs(q.center.x - p.x) > 11 || std::abs(q.center.y - p.y) > 9) continue;
        float d = q.center.getDistanceFrom(p);
        if (d < bd) { bd = d; best = q; }
    }
    return best;
}

// ---------------------------------------------------------------- painter

namespace BoxPainter {

static void header(GC& g, const BoxGeo& geo, AppModel& m) {
    auto& node = *geo.node;
    float mid = BoxLayout::header / 2;
    for (auto& [b, r] : geo.buttons) {
        Pt c = r.getCentre();
        switch (b) {
            case BoxGeo::bypass: {
                Rect dot(c.x - 4.5f, c.y - 4.5f, 9, 9);
                if (!node.bypassed) g.fillEllipse(dot, Theme::text());
                g.strokeEllipse(dot.reduced(0.5f), node.bypassed ? Theme::dim() : Theme::text(), 1);
                break;
            }
            case BoxGeo::collapse: Icons::dash(g, c); break;
            case BoxGeo::close: Icons::xmark(g, c); break;
            case BoxGeo::audioMenu: Icons::waveform(g, c); break;
            case BoxGeo::resetAuto: Icons::resetArrow(g, c); break;
            case BoxGeo::clearPattern: Icons::trash(g, c); break;
            case BoxGeo::eraser: Icons::eraser(g, c, m.erasing.count(node.id) > 0); break;
            case BoxGeo::autoRec: {
                bool on = m.autoRecording.count(node.id) > 0;
                Rect ring(c.x - 4.5f, c.y - 4.5f, 9, 9);
                if (on) g.fillEllipse(ring, Theme::rec);
                g.strokeEllipse(ring.reduced(0.5f), on ? Theme::rec : Theme::dim(), 1);
                g.fillEllipse(Rect(c.x - 1.5f, c.y - 1.5f, 3, 3), on ? juce::Colours::white.withAlpha(0.9f) : Theme::dim());
                break;
            }
        }
    }
    auto t = geo.titleRect;
    if (Theme::textMode()) {
        auto tag = juce::String(" (") + Theme::categoryTag(geo.spec->category) + ")";
        juce::String lead = " ";        // switched off: faded, no mark
        auto name = lead + fitText(juce::String::fromUTF8(geo.spec->name.c_str()), 11, std::max(t.getWidth() - textWidth(tag + lead, 11) - 16, 24.0f), true);
        float nw = textWidth(name, 11, true), tw = textWidth(tag + " ", 11);
        g.textLeft(name, { t.getX(), mid }, 11, node.bypassed ? Theme::comment() : Theme::text(), true);
        if (t.getWidth() >= nw + tw) g.textLeft(tag + " ", { t.getX() + nw, mid }, 11, Theme::dim());
        return;
    }
    if (Theme::code()) {
        // `name (type)` - commented out (`// name (type)`) when the box is switched off
        auto nm = juce::String::fromUTF8(geo.spec->name.c_str());
        auto tag = juce::String(" (") + Theme::categoryTag(geo.spec->category) + ")";
        struct Part { juce::String s; juce::Colour c; bool bold; };
        std::vector<Part> parts = node.bypassed
            ? std::vector<Part> { { nm, Theme::comment(), false }, { tag, Theme::comment(), false } }
            : std::vector<Part> { { "", Theme::keyword(), false }, { nm, Theme::function(), true }, { tag, Theme::dim(), false } };
        float x = t.getX();
        for (size_t k = 0; k < parts.size(); ++k) {
            float room = t.getRight() - x;
            if (room <= 8) break;
            // the name shortens before the type tag goes
            auto s = k == 1 ? fitText(parts[k].s, 11, std::max(room - textWidth(tag, 11) - 8, 24.0f), parts[k].bold) : parts[k].s;
            if (k != 1 && textWidth(s, 11, parts[k].bold) > room) break;
            float w = textWidth(s, 11, parts[k].bold);
            if (k == 1 && !node.bypassed) {   // the name in reverse video, like a label on a terminal screen
                g.fill(Rect(x - 3, mid - 7, w + 6, 14), Theme::function());
                g.textLeft(s, { x, mid }, 11, Theme::box(), parts[k].bold);
                x += w + 6;
                continue;
            }
            g.textLeft(s, { x, mid }, 11, parts[k].c, parts[k].bold);
            x += w;
        }
        return;
    }
    auto name = fitText(juce::String::fromUTF8(geo.spec->name.c_str()), 11, t.getWidth(), true);
    g.textLeft(name, { t.getX(), mid }, 11, node.bypassed ? Theme::dim() : Theme::text(), true);
    if (node.bypassed) g.fill(Rect(t.getX(), mid, textWidth(name, 11, true), 1), Theme::dim());
}

static void portRowsDraw(GC& g, const BoxGeo& geo) {
    auto p = BoxLayout::ports(*geo.node, *geo.spec, geo.hw);
    int rows = BoxLayout::portRows(*geo.node, *geo.spec, geo.hw);
    bool outLabels = !BoxLayout::rowOutlets(geo.node->kind);
    for (int r = 0; r < rows; ++r) {
        float y = BoxLayout::header + 3 + float(r) * BoxLayout::portRow + BoxLayout::portRow / 2;
        if (geo.node->kind != "arrange" && r < int(p.ins.size())) g.textLeft(p.ins[size_t(r)], { 10, y }, 9, Theme::comment());
        if (outLabels && r < int(p.outs.size())) g.textRight(p.outs[size_t(r)], { geo.w - 10, y }, 9, Theme::comment());
    }
    for (auto& [i, q] : geo.mixButtons()) {
        bool on = BoxLayout::param(*geo.node, geo.spec->params[size_t(i)].key.c_str(), 0) > 0.5f, solo = i >= MixerLayout::soloBase;
        g.fillRounded(q, 2, on ? (solo ? Theme::meterYellow() : Theme::text()) : Theme::row());
        if (!on) g.strokeRounded(q.reduced(0.5f), 2, Theme::border(), 1);
        g.text(solo ? "S" : "M", q.getCentre(), 8, on ? (solo ? juce::Colours::black : Theme::box()) : Theme::dim(), true);
    }
    if (geo.node->kind == "slider" || geo.node->kind == "knob")
        g.textRight("multi", { geo.w - 10, BoxLayout::outlet(*geo.node, *geo.spec, geo.hw, 8).y - float(geo.node->y) }, 9, Theme::dim());
}

Rect meterRect(const BoxGeo& geo, int r) {
    auto p = BoxLayout::ports(*geo.node, *geo.spec, geo.hw);
    float y = BoxLayout::header + 3 + float(r) * BoxLayout::portRow + BoxLayout::portRow / 2;
    float l = r < int(p.ins.size()) ? textWidth(p.ins[size_t(r)], 9) : 0;
    float rr = r < int(p.outs.size()) && !BoxLayout::rowOutlets(geo.node->kind) ? textWidth(p.outs[size_t(r)], 9) : 0;
    float x0 = 10 + l + 6, x1 = geo.w - 10 - rr - 6;
    return Rect(x0, y - 2, std::max(x1 - x0, 0.0f), 4);
}

static void collapsedRows(GC& g, const BoxGeo& geo) {
    auto left = BoxLayout::collapsedLeft(*geo.node, *geo.spec), right = BoxLayout::collapsedRight(*geo.node, *geo.spec);
    for (int r = 0; r < int(std::max(left.size(), right.size())); ++r) {
        float y = BoxLayout::header + 3 + float(r) * BoxLayout::portRow + BoxLayout::portRow / 2;
        if (r < int(left.size())) g.textLeft(BoxLayout::inletName(*geo.spec, left[size_t(r)]), { 10, y }, 9, Theme::comment());
        if (r < int(right.size())) g.textRight(juce::String::fromUTF8(geo.spec->outputs[size_t(right[size_t(r)])].c_str()), { geo.w - 10, y }, 9, Theme::comment());
    }
}

void trigger(GC& g, Rect r, const ParamSpec& ps) {
    auto nm = juce::String::fromUTF8(ps.name.c_str());
    if (Theme::code()) {   // a text button: [REC]
        g.text("[" + nm + "]", r.getCentre(), 9, ps.key == "rec" ? Theme::rec : Theme::function());
        return;
    }
    g.fillRounded(r, 2, Theme::row());
    g.strokeRounded(r.reduced(0.5f), 2, Theme::border(), 1);
    g.text(nm, r.getCentre(), 9, ps.key == "rec" ? Theme::rec : Theme::function(), true);
}

/// terminal's frame: half a character in from the edges
Rect textFrame(float w, float h) { return Rect(4, 3, w - 8, h - 6); }

/// A value's colour: numbers, strings (choices) and keywords (on / off) in the terminal skin; text otherwise.
static juce::Colour valueColour(const ParamSpec& ps) {
    return ps.kind == ParamKind::toggle ? Theme::keyword() : ps.kind == ParamKind::choice ? Theme::string() : Theme::number();
}

static float advance11() { return textWidth("0000000000", 11) / 10; }

/// terminal: a soft grey bar behind the value - the name (up to 11 characters), the bar, the number in its own column
static void meterRow(GC& g, Rect r, const ParamSpec& ps, float value, std::optional<float> live) {
    float y = r.getCentreY(), ch = advance11();
    float numberW = ch * 6, col = r.getX() + std::min(std::round(r.getWidth() * 0.42f), ch * 11 + 8);
    auto name = fitText(juce::String::fromUTF8(ps.name.c_str()), 11, std::max(col - r.getX() - 8, 8.0f));
    g.textLeft(name, { r.getX() + 4, y }, 11, Theme::variable());
    Rect track(col, r.getY() + 3, std::max(r.getRight() - 4 - numberW - col, 8.0f), r.getHeight() - 6);
    float shown = ps.normalized(live.value_or(value));
    g.fill(track, Theme::fill().withMultipliedAlpha(0.12f));
    if (shown > 0.001f)
        g.fill(track.withWidth(track.getWidth() * std::min(shown, 1.0f)), Theme::fill().withMultipliedAlpha(Theme::inkAlpha(live ? 0.55f : 0.4f)));
    g.textRight(juce::String::fromUTF8(ps.display(live.value_or(value)).c_str()), { r.getRight() - 4, y }, 11, Theme::number());
}

/// the code skins' rows: a line of a listing - `NAME ........ VALUE`, toggles `[X]`, choices `<REELS>` (terminal: the
/// numbers as soft bars; hud: a strip of cells along the bottom)
static void codeRow(GC& g, Rect r, const ParamSpec& ps, float value, std::optional<float> live) {
    bool isChoice = ps.kind == ParamKind::choice;
    if (Theme::textMode() && ps.kind != ParamKind::toggle && !isChoice) { meterRow(g, r, ps, value, live); return; }
    juce::String text = juce::String::fromUTF8(ps.display(live.value_or(value)).c_str());
    std::optional<float> meter = ps.normalized(value);
    bool recOn = false;
    if (ps.kind == ParamKind::toggle) { recOn = value > 0.5f && ps.key == "rec"; text = value > 0.5f ? "[X]" : "[ ]"; meter.reset(); }
    else if (isChoice) { text = "<" + text + ">"; meter.reset(); }
    float y = r.getCentreY() - 1.5f, vw = textWidth(text, 11), valueX = r.getRight() - 4;
    auto name = fitText(juce::String::fromUTF8(ps.name.c_str()), 11, std::max(valueX - vw - 10 - (r.getX() + 4), 8.0f));
    float nw = textWidth(name, 11);
    g.textLeft(name, { r.getX() + 4, y }, 11, Theme::variable());
    g.textRight(text, { valueX, y }, 11, recOn ? Theme::rec : valueColour(ps));
    float dot = advance11(), from = r.getX() + 4 + nw + dot, to = valueX - vw - dot;   // dot leaders
    if (to > from + dot) g.textRight(juce::String::repeatedString(".", int((to - from) / dot)), { to, y }, 11, Theme::faint());
    if (meter) {
        Rect strip(r.getX() + 4, r.getBottom() - 3, r.getWidth() - 8, 2);
        int n = int(strip.getWidth() / 3), lit = int(std::round(float(n) * std::clamp(*meter, 0.0f, 1.0f)));
        for (int k = 0; k < n; ++k) g.fill(Rect(strip.getX() + float(k) * 3, strip.getY(), 2, strip.getHeight()), k < lit ? Theme::fill() : Theme::fill().withMultipliedAlpha(0.25f));
        if (live) g.fill(Rect(strip.getX() + strip.getWidth() * ps.normalized(*live) - 1, r.getBottom() - 5, 2, 4), Theme::selected());
    }
}

void paramRow(GC& g, Rect r, const ParamSpec& ps, float value) {
    if (Theme::code()) { codeRow(g, r, ps, value, std::nullopt); return; }
    float fill = ps.normalized(value);
    juce::String text = juce::String::fromUTF8(ps.display(value).c_str());
    bool recOn = false;
    float trailing = 0;
    if (ps.kind == ParamKind::toggle) { fill = value > 0.5f ? 1.0f : 0.0f; text = value > 0.5f ? "on" : "off"; recOn = value > 0.5f && ps.key == "rec"; }
    else if (ps.kind == ParamKind::choice) trailing = 16;
    g.fill(r, Theme::row());
    g.fill(Rect(r.getX(), r.getY(), r.getWidth() * std::clamp(fill, 0.0f, 1.0f), r.getHeight()), recOn ? Theme::rec.withMultipliedAlpha(0.5f) : Theme::fill());
    float valueX = r.getRight() - 6 - trailing;
    float vw = textWidth(text, 11);
    auto name = fitText(juce::String::fromUTF8(ps.name.c_str()), 11, std::max(valueX - vw - 4 - (r.getX() + 6), 8.0f));
    g.textLeft(name, { r.getX() + 6, r.getCentreY() }, 11, Theme::variable());
    g.textRight(text, { valueX, r.getCentreY() }, 11, recOn ? Theme::rec : valueColour(ps));
    if (ps.kind == ParamKind::choice) g.text(juce::String::fromUTF8("\xe2\x96\xbe"), { r.getRight() - 9, r.getCentreY() }, 11, Theme::dim());
}

void liveRow(GC& g, Pt size, const ParamSpec& ps, float base, float live, bool automated) {
    if (Theme::code()) {
        g.fill(Rect(0, 0, size.x, size.y), Theme::row());
        codeRow(g, Rect(0, 0, size.x, size.y), ps, automated ? live : base, live);
        return;
    }
    float n = ps.normalized(live);
    g.fill(Rect(0, 0, size.x, size.y), Theme::row());
    float trailing = 0, fill = ps.normalized(base);
    bool recOn = false;
    if (ps.kind == ParamKind::toggle) { fill = base > 0.5f ? 1.0f : 0.0f; recOn = base > 0.5f && ps.key == "rec"; }
    else if (ps.kind == ParamKind::choice) trailing = 16;
    if (automated) {
        g.fill(Rect(0, 0, size.x * n, size.y), Theme::fill());
        g.fill(Rect(0, 0, 2, size.y), Theme::rec);
    } else {
        g.fill(Rect(0, 0, size.x * fill, size.y), recOn ? Theme::rec.withMultipliedAlpha(0.5f) : Theme::fill());
        g.fill(Rect(std::max(0.0f, size.x * n - 1), 0, 2, size.y), Theme::text());
    }
    juce::String text = juce::String::fromUTF8(ps.display(live).c_str());
    float vw = textWidth(text, 11);
    auto name = fitText(juce::String::fromUTF8(ps.name.c_str()), 11, std::max(size.x - 6 - trailing - vw - 4 - 6, 8.0f));
    g.textLeft(name, { 6, size.y / 2 }, 11, Theme::variable());
    g.textRight(text, { size.x - 6 - trailing, size.y / 2 }, 11, valueColour(ps));
    if (ps.kind == ParamKind::choice) g.text(juce::String::fromUTF8("\xe2\x96\xbe"), { size.x - 9, size.y / 2 }, 11, Theme::dim());
}

static void portsDraw(GC& g, const BoxGeo& geo, AppModel& m) {
    for (auto& p : geo.ports()) {
        bool connected = m.isPortConnected(geo.node->id, p.port, p.output);
        float cx = p.center.x;
        bool left = p.center.x < geo.w / 2;
        // terminal: every port a circle centred on its side line, drawn over it (filled, so no line shows through)
        if (Theme::textMode()) { auto f = textFrame(geo.w, geo.h); cx = left ? f.getX() : f.getRight(); }
        Rect r(cx - p.size / 2, p.center.y - p.size / 2, p.size, p.size);
        if (geo.node->kind == "arrange") {   // each track's pair is labelled L / R beside its ports
            auto& names = p.output ? geo.spec->outputs : geo.spec->inputs;
            bool trackPort = p.output ? (p.port >= 3 && p.port < int(names.size())) : p.port < int(names.size());
            if (trackPort) {
                auto side = juce::String::fromUTF8(names[size_t(p.port)].c_str()).fromLastOccurrenceOf(" ", false, false);
                auto f = textFrame(geo.w, geo.h);
                float gap = p.size / 2 + 3;     // clear of the circle centred on the frame line
                float tx = Theme::textMode() ? (left ? f.getX() + gap : f.getRight() - gap) : (left ? 8.0f : geo.w - 8);
                if (left) g.textLeft(side, { tx, p.center.y }, 8, Theme::comment()); else g.textRight(side, { tx, p.center.y }, 8, Theme::comment());
            }
        }
        g.fillEllipse(r, p.output || connected ? Theme::text() : Theme::box());
        g.strokeEllipse(r.reduced(0.5f), p.port >= kParamPortBase && !connected ? Theme::faint() : Theme::text(), 1);
    }
}

void paint(GC& g, const BoxGeo& geo, AppModel& m, bool selected, bool dropTarget, const std::set<int>& liveRows, NativeDisplay* display) {
    auto& node = *geo.node; auto& spec = *geo.spec;
    Rect box(0, 0, geo.w, geo.h);
    float rad = Theme::radius();
    g.fillSolid(box, rad, Theme::box());
    if (Theme::textMode()) {
        // a frame all round; selected: one thick frame instead (mostly outside the line, clear of the text)
        auto f = textFrame(geo.w, geo.h);
        if (selected) g.frame(f.expanded(1.5f), std::max(5.0f, g.ppp * 2.5f), Theme::selected().withMultipliedAlpha(node.bypassed ? 0.35f : 1));
        else g.frame(f, 1, Theme::border().withMultipliedAlpha(node.bypassed ? 0.35f : 1));
    } else {
        g.strokeRounded(box.reduced(0.5f), rad, selected ? Theme::selected() : Theme::border(), 1);
    }
    {   // frames, from the edge in: the section colour (view > Select type), then the box's own highlight
        float inset = 0;
        for (auto hex : { m.typeColour(node), node.highlight }) {
            if (!hex || hex->length() != 7) continue;
            g.strokeRounded(box.reduced(inset + 1.25f), rad, juce::Colour::fromString("ff" + hex->substring(1)), 2.5f);
            inset += 2.5f;
        }
        if (inset > 0 && selected) g.strokeRounded(box.reduced(inset + 0.5f), 2, Theme::selected(), 1);
    }
    header(g, geo, m);
    if (!node.collapsed && !Theme::code()) g.fill(Rect(0, BoxLayout::header - 1, geo.w, 1), Theme::border().withMultipliedAlpha(0.6f));
    g.dimmed(node.bypassed ? 0.35f : 1.0f, [&] {
        if (node.collapsed) collapsedRows(g, geo);
        else {
            portRowsDraw(g, geo);
            for (auto& [i, r] : geo.triggers()) trigger(g, r, spec.params[size_t(i)]);
            for (auto& [i, r] : geo.rows()) if (!liveRows.count(i)) paramRow(g, r, m.rowSpec(node, spec, i), m.value(node, i, spec));   // mixers: rows named after what plays into them
        }
        if (auto d = geo.display(); d && display) display->paintStatic(g, *d);
    });
    portsDraw(g, geo, m);
    if (auto r = geo.grip()) {
        if (Theme::textMode()) { auto f = textFrame(geo.w, geo.h); g.fillEllipse(Rect(f.getRight() - 7, f.getBottom() - 7, 4, 4), Theme::dim()); }
        else g.fillEllipse(Rect(r->getRight() - 8.5f, r->getBottom() - 8.5f, 5, 5), Theme::dim());
    }
    if (dropTarget) {
        g.fillSolid(box, rad, Theme::text().withMultipliedAlpha(0.06f));
        g.strokeRounded(box.reduced(1), rad, Theme::text(), 2);
    }
}

void paintText(GC& g, const PatchNode& n, Pt size, bool selected, bool editing) {
    if (!editing) {
        auto t = n.text.value_or("");
        auto lines = juce::StringArray::fromLines(t.isEmpty() ? juce::String("text") : t);
        for (int k = 0; k < lines.size(); ++k) g.textLeft(lines[k], { 5, 3 + float(k) * 15 + 7.5f }, 12, t.isEmpty() ? Theme::faint() : Theme::text());
    }
    if (selected || editing) {
        juce::Path p; p.addRectangle(Rect(0, 0, size.x, size.y).reduced(0.5f));
        g.stroke(p, Theme::dim().withMultipliedAlpha(0.6f), 0.75f, false, { 3, 2 });
    }
}

void paintGroup(GC& g, const PatchGroup& group, Pt size, bool selected, bool renaming) {
    Rect r(0, 0, size.x, size.y);
    g.fillSolid(r, 6, Theme::text().withMultipliedAlpha(Theme::boxIsLight() ? 0.07f : 0.09f));
    g.strokeRounded(r.reduced(0.5f), 6, selected ? Theme::text().withMultipliedAlpha(0.6f) : Theme::text().withMultipliedAlpha(0.18f), 1);
    if (!renaming) g.textLeft(group.name, { 10, 14 }, 11, Theme::dim(), true);
}

}

} // namespace pn
