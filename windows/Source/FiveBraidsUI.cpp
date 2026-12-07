// five braids' box: what's playing, and five faders that play one setting of all five voices. Stretch it and it
// shows more: taller — volume faders, then every setting of every voice as small bars; wider — the algorithms,
// the chords and a keyboard of what's playing. A port of FiveBraidsView.swift.
#include "Displays.h"
#include "ModulesShared.h"
#include "AppModel.h"

namespace pn {

namespace {

namespace L = FiveBraidsLayout;
juce::String u8s(const std::string& s) { return juce::String::fromUTF8(s.c_str()); }

constexpr float headH = 16, numH = 14, valH = 14, volH = 6 + 44 + 14, rowH = 19, allH = 8 + float(L::perVoice) * rowH;
constexpr float minBar = 90, cellH = 16, keysH = 56;
constexpr int lowKey = 24, highKey = 84;

bool isBlack(int n) { int m = ((n % 12) + 12) % 12; return m == 1 || m == 3 || m == 6 || m == 8 || m == 10; }
float gridH(int n, int cols) { return 12 + float((n + cols - 1) / cols) * cellH + 8; }

struct Geo {
    Rect main;
    std::vector<Rect> cols, nums, bars, vals, vols, volVals;
    std::vector<std::vector<Rect>> rows;
    std::optional<Rect> side, keys;
    std::vector<Rect> algos, chords;
    std::optional<Pt> algoLabel, chordLabel;
    bool sideBySide = false;
    int chordCols = 4;
};

Geo geo(Rect r) {
    Geo g; g.main = r;
    // wide: a panel at the side for the algorithms and chords, and the keyboard right across the bottom
    if (r.getWidth() >= 520) {
        float h = r.getHeight();
        if (h >= 300) { g.keys = Rect(r.getX(), r.getBottom() - keysH, r.getWidth(), keysH); h -= keysH + 10; }
        // the chords go under the algorithms when there's room, otherwise beside them
        float sideH = h - headH, algoH = gridH(int(L::algos.size()), 3);
        int chordN = int(L::chords.size()) + 1;
        bool fits4 = algoH + gridH(chordN, 4) <= sideH, fits6 = algoH + gridH(chordN, 6) <= sideH;
        g.sideBySide = !fits4 && r.getWidth() >= 820;
        g.chordCols = fits4 ? 4 : fits6 ? 6 : 4;
        float sw = g.sideBySide ? std::min(r.getWidth() * 0.5f, 600.0f)
                 : g.chordCols == 6 ? std::min(std::max(r.getWidth() * 0.5f, 200.0f), 360.0f) : std::min(std::max(r.getWidth() * 0.38f, 200.0f), 300.0f);
        g.side = Rect(r.getRight() - sw, r.getY() + headH, sw, h - headH);
        g.main = Rect(r.getX(), r.getY(), r.getWidth() - sw - 14, h);
    }
    auto m = g.main;
    float top = m.getY() + headH, h = m.getBottom() - top;
    float base = numH + valH + minBar;
    bool hasVol = h >= base + volH, hasAll = hasVol && h >= base + volH + allH;
    // the room left for the two bars: the volume bar grows with it, about 40 % of it, never under 44
    float room = h - numH - valH - (hasVol ? volH - 44 : 0) - (hasAll ? allH : 0);
    float volBarH = hasVol ? std::max(44.0f, std::round(room * 0.4f)) : 0;
    float barH = std::max(room - volBarH, 10.0f);
    float gap = 8, w = (m.getWidth() - gap * float(L::voices - 1)) / float(L::voices);
    for (int k = 0; k < L::voices; ++k) {
        float x = m.getX() + float(k) * (w + gap), y = top;
        g.cols.push_back(Rect(x, top, w, h));
        g.nums.push_back(Rect(x, y, w, numH - 3)); y += numH;
        g.bars.push_back(Rect(x, y, w, barH)); y += barH;
        g.vals.push_back(Rect(x, y, w, valH)); y += valH;
        if (hasVol) {
            g.vols.push_back(Rect(x, y + 6, w, volBarH));
            g.volVals.push_back(Rect(x, y + 6 + volBarH, w, 14)); y += volH - 44 + volBarH;
        }
        if (hasAll) {
            y += 8;
            std::vector<Rect> rs;
            for (int s = 0; s < L::perVoice; ++s) rs.push_back(Rect(x, y + float(s) * rowH, w, rowH));
            g.rows.push_back(rs);
        }
    }
    if (g.side) {
        auto s = *g.side;
        auto grid = [](int n, int cols, Rect a) -> std::optional<std::vector<Rect>> {
            int rows = (n + cols - 1) / cols;
            if (12 + float(rows) * cellH > a.getHeight()) return std::nullopt;
            float cw = a.getWidth() / float(cols);
            std::vector<Rect> out;
            for (int i = 0; i < n; ++i) out.push_back(Rect(a.getX() + float(i % cols) * cw, a.getY() + 12 + float(i / cols) * cellH, cw - 2, cellH - 2));
            return out;
        };
        int nA = int(L::algos.size()), nC = int(L::chords.size()) + 1;
        if (g.sideBySide) {
            float aw = (s.getWidth() - 12) * 0.45f;
            Rect ar(s.getX(), s.getY(), aw, s.getHeight()), cr(ar.getRight() + 12, s.getY(), s.getWidth() - aw - 12, s.getHeight());
            if (auto a = grid(nA, 3, ar)) { g.algos = *a; g.algoLabel = Pt(ar.getX(), ar.getY() + 5); }
            for (int cols = 4; cols <= 8; ++cols)
                if (auto c = grid(nC, cols, cr)) { g.chords = *c; g.chordLabel = Pt(cr.getX(), cr.getY() + 5); break; }
        } else {
            if (auto a = grid(nA, 3, s)) { g.algos = *a; g.algoLabel = Pt(s.getX(), s.getY() + 5); }
            float cy = s.getY() + gridH(nA, 3);
            if (!g.algos.empty())
                if (auto c = grid(nC, g.chordCols, Rect(s.getX(), cy, s.getWidth(), s.getBottom() - cy))) { g.chords = *c; g.chordLabel = Pt(s.getX(), cy + 5); }
        }
    }
    return g;
}

/// The chord's name from the notes playing (as on a chord chart: Am7, C/G …).
juce::String chordName(const std::vector<int>& ns) {
    if (ns.empty()) return juce::String::fromUTF8("\xe2\x80\x94");
    int bass = *std::min_element(ns.begin(), ns.end());
    std::vector<int> pcs;
    for (int n : ns) { int pc = ((n % 12) + 12) % 12; if (std::find(pcs.begin(), pcs.end(), pc) == pcs.end()) pcs.push_back(pc); }
    int b = ((bass % 12) + 12) % 12;
    std::vector<int> order { b };
    for (int pc : pcs) if (pc != b) order.push_back(pc);
    for (int r : order) {
        for (auto& c : L::chords) {
            std::set<int> set { r % 12 };
            for (int iv : c.iv) set.insert((iv + r) % 12);
            bool all = set.size() == pcs.size();
            for (int pc : pcs) if (!set.count(pc)) all = false;
            if (all) {
                std::string nice = c.name == "maj" ? "" : c.name == "min" ? "m" : c.name;
                return u8s(L::notes[size_t(r)] + nice + (r != b ? "/" + L::notes[size_t(b)] : ""));
            }
        }
    }
    if (pcs.size() == 1) return u8s(L::notes[size_t(pcs[0])]);
    juce::StringArray a;
    for (int pc : pcs) a.add(u8s(L::notes[size_t(pc)]));
    return a.joinIntoString(" ");
}

class FiveBraidsDisplay : public NativeDisplay {
public:
    using NativeDisplay::NativeDisplay;

    int which() const { return std::clamp(int(std::round(p("faders", 0))), 0, L::perVoice - 1); }
    int selected() const { return std::clamp(int(std::round(p("sel", 0))), 0, L::voices - 1); }
    float value(int i) const { auto& ps = spec.params[size_t(i)]; return p(ps.key, ps.def); }
    float norm(int i) const { return spec.params[size_t(i)].normalized(value(i)); }

    std::vector<int> notes() {
        std::vector<int> out;
        auto* d = dsp();
        if (!d) return out;
        for (int k = 0; k < L::voices; ++k)
            if (p("l" + std::to_string(k + 1), 0.8f) > 0.01f) out.push_back(int(std::round(d->readouts[size_t(k)])));
        return out;
    }

    std::vector<LivePart> parts(Rect r) override {
        return { part("faders", r, [this] {
            int64_t h = LiveSig::patch(node);
            if (auto* d = dsp()) for (int k = 0; k < L::voices; ++k) LiveSig::mix(h, int64_t(std::lround(d->readouts[size_t(k)])));
            LiveSig::mix(h, grabbedKey());
            return h;
        }, [this](GC& g, Pt size) { draw(g, size); }, 2) };
    }

    /// A vertical bar, exactly the rows' bar stood on end: a pale track, the value in soft grey.
    void vBar(GC& g, Rect b, float f, bool held) {
        float y = b.getBottom() - f * b.getHeight();
        Rect v(b.getX(), y, b.getWidth(), b.getBottom() - y);
        if (Theme::code()) {
            g.fill(b, Theme::fill().withMultipliedAlpha(0.12f));
            if (f > 0.001f) g.fill(v, Theme::fill().withMultipliedAlpha(Theme::inkAlpha(held ? 0.55f : 0.4f)));
        } else { g.fill(b, Theme::row()); g.fill(v, Theme::fill()); }
    }
    void hBar(GC& g, Rect b, float f, bool held) {
        Rect v(b.getX(), b.getY(), b.getWidth() * std::min(f, 1.0f), b.getHeight());
        if (Theme::code()) {
            g.fill(b, Theme::fill().withMultipliedAlpha(0.12f));
            if (f > 0.001f) g.fill(v, Theme::fill().withMultipliedAlpha(Theme::inkAlpha(held ? 0.55f : 0.4f)));
        } else { g.fill(b, Theme::row()); g.fill(v, Theme::fill()); }
    }
    void button(GC& g, Rect q, const juce::String& t, bool on) {
        if (on) g.fill(q, Theme::text()); else g.frame(q, 1, Theme::faint());
        g.text(fitText(t, 9, q.getWidth() - 4), q.getCentre(), 9, on ? Theme::inverse() : Theme::text());
    }

    /// The value of voice k's setting s, in words: the note for freq, the setting's own words otherwise.
    juce::String label(int k, int s) {
        int i = L::base(k) + s;
        auto& ps = spec.params[size_t(i)];
        float v = value(i);
        switch (s) {
        case 0: {
            auto* d = dsp();
            int n = int(std::round(d ? d->readouts[size_t(k)] : v + 48));
            return u8s(L::notes[size_t(((n % 12) + 12) % 12)]) + juce::String(int(std::floor(double(n) / 12)) - 1);
        }
        case 5: return std::abs(v) < 0.02f ? juce::String("C") : juce::String(v < 0 ? "L" : "R") + juce::String(int(std::round(std::abs(v) * 100)));
        case 7: return v >= 4990 ? juce::String("drone") : u8s(ps.display(v));
        case 9: return v >= 15.99f ? juce::String("off") : u8s(ps.display(v));
        case 10: return std::round(v) <= 1 ? juce::String("off") : juce::String::fromUTF8("\xc3\xb7") + juce::String(int(std::round(v)));
        default: return u8s(ps.display(v));
        }
    }

    void draw(GC& g, Pt size) {
        Rect r(0, 0, size.x, size.y);
        auto ge = geo(r);
        g.textLeft("playing", { 0, headH / 2 - 2 }, 9, Theme::dim());
        g.textRight(chordName(notes()), { ge.main.getRight(), headH / 2 - 2 }, 11, Theme::text(), true);
        int sel = selected(), w = which();
        for (int k = 0; k < L::voices; ++k) {
            auto num = ge.nums[size_t(k)];
            if (k == sel) g.fill(num, Theme::text());
            g.text(juce::String(k + 1), num.getCentre(), 9, k == sel ? Theme::inverse() : Theme::dim(), k == sel);
            int i = L::base(k) + w;
            vBar(g, ge.bars[size_t(k)], norm(i), grab == Grab { 0, k, 0 });
            auto vr = ge.vals[size_t(k)];
            g.text(fitText(label(k, w), 9, vr.getWidth()), { vr.getCentreX(), vr.getCentreY() + 1 }, 9, Theme::text());
            if (k < int(ge.vols.size())) {
                vBar(g, ge.vols[size_t(k)], norm(L::base(k) + 4), grab == Grab { 1, k, 0 });
                auto q = ge.volVals[size_t(k)];
                g.text("vol " + label(k, 4), { q.getCentreX(), q.getCentreY() + 1 }, 9, Theme::dim());
            }
            if (k < int(ge.rows.size())) {
                for (int s = 0; s < L::perVoice; ++s) {
                    auto q = ge.rows[size_t(k)][size_t(s)];
                    bool on = s == w;
                    juce::String name = s == 8 ? juce::String::fromUTF8("env\xe2\x86\x92tmb") : u8s(L::voiceParams[size_t(s)]);
                    auto val = label(k, s);
                    float vw = textWidth(val, 8);
                    g.textLeft(fitText(name, 8, std::max(q.getWidth() - vw - 4, 8.0f), on), { q.getX(), q.getY() + 5 }, 8, on ? Theme::text() : Theme::dim(), on);
                    g.textRight(val, { q.getRight(), q.getY() + 5 }, 8, on ? Theme::text() : Theme::dim());
                    hBar(g, Rect(q.getX(), q.getY() + 11, q.getWidth(), 5), norm(L::base(k) + s), grab == Grab { 2, k, s } || on);
                }
            }
        }
        if (ge.algoLabel) {
            g.textLeft("algorithm", *ge.algoLabel, 9, Theme::dim());
            int a = clampIndex(value(0), int(L::algos.size()));
            for (size_t k = 0; k < ge.algos.size(); ++k) button(g, ge.algos[k], u8s(L::algos[k]), int(k) == a);
        }
        if (ge.chordLabel) {
            g.textLeft("chords", *ge.chordLabel, 9, Theme::dim());
            int c = clampIndex(value(7), int(L::chords.size()) + 1);
            for (size_t k = 0; k < ge.chords.size(); ++k) button(g, ge.chords[k], k == 0 ? juce::String("off") : u8s(L::chords[k - 1].name), int(k) == c);
        }
        if (ge.keys) drawKeys(g, *ge.keys);
    }

    struct Key { int n; Rect r; bool black; };
    static std::vector<int> whites() { std::vector<int> w; for (int n = lowKey; n <= highKey; ++n) if (!isBlack(n)) w.push_back(n); return w; }
    std::vector<Key> keyRects(Rect kb) {
        auto ws = whites();
        float ww = kb.getWidth() / float(ws.size());
        std::vector<Key> out;
        for (size_t i = 0; i < ws.size(); ++i) out.push_back({ ws[i], Rect(kb.getX() + float(i) * ww, kb.getY(), ww, kb.getHeight()), false });
        for (int n = lowKey; n <= highKey; ++n) {
            if (!isBlack(n)) continue;
            auto it = std::find(ws.begin(), ws.end(), n - 1);
            if (it == ws.end()) continue;
            float i = float(it - ws.begin());
            out.push_back({ n, Rect(kb.getX() + (i + 1) * ww - ww * 0.32f, kb.getY(), ww * 0.64f, kb.getHeight() * 0.62f), true });
        }
        return out;
    }
    int chordRootNote() const { return 48 + clampIndex(value(8), 12) + 12 * int(std::round(value(9))); }
    void drawKeys(GC& g, Rect kb) {
        auto ns = notes();
        std::set<int> playing(ns.begin(), ns.end());
        int root = chordRootNote();
        for (auto& k : keyRects(kb)) {
            bool lit = playing.count(k.n) > 0;
            g.fill(k.r, k.black ? (lit ? Theme::keyBlackLit() : Theme::keyBlack()) : (lit ? Theme::keyWhiteLit() : Theme::keyWhite()));
            if (!k.black) g.frame(k.r, 1, Theme::keyGap());
            if (k.n == root && !lit) g.fill(Rect(k.r.getX() + 2, k.r.getBottom() - 5, k.r.getWidth() - 4, 3), Theme::dim());
        }
    }

    // pointer: what's held — 0 a big fader, 1 a volume fader, 2 a setting's row (voice k, setting s)
    struct Grab { int kind = -1, k = 0, s = 0; bool operator==(const Grab& o) const { return kind == o.kind && k == o.k && s == o.s; } };
    Grab grab;
    float start = 0;
    int64_t grabbedKey() const { return grab.kind < 0 ? 0 : 1 + grab.kind * 1000 + grab.k * 20 + grab.s; }
    int paramIndex(const Grab& gr) const { return gr.kind == 0 ? L::base(gr.k) + which() : gr.kind == 1 ? L::base(gr.k) + 4 : L::base(gr.k) + gr.s; }

    static int hit(const std::vector<Rect>& rs, Pt p) { for (size_t i = 0; i < rs.size(); ++i) if (rs[i].contains(p)) return int(i); return -1; }

    bool press(Pt p, Rect r, const PointerInfo& info) override {
        auto ge = geo(r);
        auto done = [&] { model.scheduleAutosave(); return true; };
        if (int k = hit(ge.algos, p); k >= 0) { setParam("algo", float(k)); return done(); }
        if (int k = hit(ge.chords, p); k >= 0) { setParam("chord", float(k)); return done(); }
        if (ge.keys && ge.keys->contains(p)) {
            // a key sets the chord's root (black keys first: they sit on top)
            auto ks = keyRects(*ge.keys);
            const Key* found = nullptr;
            for (auto& k : ks) if (k.black && k.r.contains(p)) { found = &k; break; }
            if (!found) for (auto& k : ks) if (!k.black && k.r.contains(p)) { found = &k; break; }
            if (found) {
                int root = ((found->n % 12) + 12) % 12;
                setParam("croot", float(root));
                setParam("coct", float(std::clamp(int(std::floor(double(found->n - 48 - root) / 12)), -2, 2)));
            }
            return done();
        }
        if (int k = hit(ge.nums, p); k >= 0) { setParam("sel", float(k)); return done(); }
        Grab gr;
        if (int k = hit(ge.bars, p); k >= 0) gr = { 0, k, 0 };
        else if (int k2 = hit(ge.vols, p); k2 >= 0) gr = { 1, k2, 0 };
        else {
            for (size_t k = 0; k < ge.rows.size(); ++k) {
                int s = hit(ge.rows[k], p);
                if (s < 0) continue;
                // the name line picks what the big faders play; the bar under it sets the value
                if (p.y < ge.rows[k][size_t(s)].getY() + 10 && !info.shift) { setParam("faders", float(s)); return done(); }
                gr = { 2, int(k), s };
            }
        }
        if (gr.kind < 0) return hit(ge.cols, p) >= 0;
        int i = paramIndex(gr);
        auto& ps = spec.params[size_t(i)];
        if (info.clickCount >= 2) { model.setParam(id, i, ps.def); grab = {}; return done(); }
        grab = gr;
        start = ps.normalized(value(i));
        if (!info.shift) set(gr, p, r);            // a press on a bar jumps there; shift: fine, from where it was
        return true;
    }
    void set(const Grab& gr, Pt p, Rect r) {
        auto ge = geo(r);
        int i = paramIndex(gr);
        float n;
        if (gr.kind == 0) { auto b = ge.bars[size_t(gr.k)]; n = (b.getBottom() - p.y) / b.getHeight(); }
        else if (gr.kind == 1) { auto b = ge.vols[size_t(gr.k)]; n = (b.getBottom() - p.y) / b.getHeight(); }
        else { auto b = ge.rows[size_t(gr.k)][size_t(gr.s)]; n = (p.x - b.getX()) / b.getWidth(); }
        model.setParam(id, i, spec.params[size_t(i)].valueFromNormalized(std::clamp(n, 0.0f, 1.0f)));
    }
    void drag(Pt p, Rect r, const PointerInfo& info) override {
        if (grab.kind < 0) return;
        if (info.shift) {
            int i = paramIndex(grab);
            float d = grab.kind == 2 ? p.x - info.start.x : info.start.y - p.y;
            model.setParam(id, i, spec.params[size_t(i)].valueFromNormalized(std::clamp(start + d / 600, 0.0f, 1.0f)));
        } else set(grab, p, r);
    }
    void release(Pt, Rect, const PointerInfo&) override { grab = {}; model.scheduleAutosave(); }
    std::optional<std::pair<juce::String, juce::String>> help(Pt, Rect) override {
        return std::make_pair(juce::String("five braids"), juce::String::fromUTF8(("Each big bar is one voice's " + L::voiceParams[size_t(which())]
            + " \xe2\x80\x94 pick which setting with \"faders control\" (or click a setting's name). Click a number to show that voice's rows. "
              "Drag a bar (shift for fine), double-click to reset. Stretch the box taller for volume faders and every setting of every voice, "
              "wider for the algorithms, chords and keyboard.").c_str()));
    }
};

} // namespace

std::unique_ptr<NativeDisplay> makeFiveBraidsDisplay(AppModel& m, const PatchNode& n, const ModuleSpec& s) {
    return std::make_unique<FiveBraidsDisplay>(m, n, s);
}

} // namespace pn
