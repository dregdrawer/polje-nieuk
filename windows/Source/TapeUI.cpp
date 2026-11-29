// tape's box: two reels that turn with the tape (its speed, direction, wow and flutter), their packs growing and
// shrinking as it winds across, the tape past a guide, the head and the capstan, a VU needle, and the position bar
// (click or drag to move the tape). A port of TapeView.swift.
#include "Displays.h"
#include "ModulesTape.h"
#include "AppModel.h"

namespace pn {

namespace {

struct ReelState { double a = 0, b = 0, c = 0, t = 0, vu = 0; };
std::map<juce::String, ReelState> reels;

double nowSeconds() { return juce::Time::getMillisecondCounterHiRes() / 1000.0; }

juce::String timeText(double s) {
    double t = std::max(s, 0.0);
    return juce::String(int(t / 60)) + ":" + juce::String(std::fmod(t, 60.0), 1).paddedLeft('0', 4);
}

Rect circle(Pt c, float r) { return Rect(c.x - r, c.y - r, 2 * r, 2 * r); }

/// Where a line from p touches the circle (c, r): the lower of the two tangent points.
Pt tangent(Pt p, Pt c, float r) {
    float dx = p.x - c.x, dy = p.y - c.y, d = std::max(std::hypot(dx, dy), r + 0.01f);
    float th = std::atan2(dy, dx), ph = std::acos(r / d);
    Pt a { c.x + r * std::cos(th + ph), c.y + r * std::sin(th + ph) }, b { c.x + r * std::cos(th - ph), c.y + r * std::sin(th - ph) };
    return a.y > b.y ? a : b;
}


void drawLoop(GC& g, Pt size, DSPNode* d, const juce::String& id);

void drawDeck(GC& g, Pt size, DSPNode* d, const juce::String& id) {
    if (d->readouts[TapeLayout::loopSlot] > 0.5f) { drawLoop(g, size, d, id); return; }
    float w = size.x, h = size.y;
    double pos = d->readouts[TapeLayout::posSlot], len = d->readouts[TapeLayout::lengthSlot];
    double v = d->readouts[TapeLayout::speedSlot]; int st = int(d->readouts[TapeLayout::stateSlot]);
    double level = d->readouts[TapeLayout::levelSlot];
    auto& s = reels[id];
    double now = nowSeconds();
    double dt = s.t == 0 ? 0 : std::min(now - s.t, 0.1);
    s.t = now;

    float R = std::max(std::min(h * 0.38f, w * 0.17f), 8.0f), hub = R * 0.27f, full = R * 0.93f;
    float cy = h * 0.42f;
    Pt c1 { w * 0.28f, cy }, c2 { w * 0.72f, cy };
    double reel = std::max(len * 1.15, 60.0);
    double f = std::clamp(pos / reel, 0.0, 1.0);
    float r1 = float(std::sqrt(double(hub * hub) + (1 - f) * double(full * full - hub * hub)));
    float r2 = float(std::sqrt(double(hub * hub) + f * double(full * full - hub * hub)));
    double lin = 70 * v * dt;
    s.a += lin / double(r1); s.b += lin / double(r2); s.c += lin / 4.5;
    s.vu += (std::min(level, 1.6) - s.vu) * std::min(dt * 10, 1.0);

    float baseY = h - 9;
    Pt guide { w * 0.38f, baseY }, head { w * 0.5f, baseY }, cap { w * 0.62f, baseY };
    juce::Path tape;
    tape.startNewSubPath(tangent(guide, c1, r1));
    tape.lineTo(guide); tape.lineTo(head); tape.lineTo(cap);
    tape.lineTo(tangent(cap, c2, r2));
    g.stroke(tape, Theme::dim(), 1.6f);

    struct Reel { Pt c; float rp; double ang; };
    for (auto& [c, rp, ang] : { Reel { c1, r1, s.a }, Reel { c2, r2, s.b } }) {
        double a = -ang;                                  // forward: both reels turn anticlockwise
        g.fillEllipse(circle(c, R), Theme::row());
        g.fillEllipse(circle(c, rp), Theme::fill());
        g.strokeEllipse(circle(c, rp - 0.5f), Theme::dim(), 1);
        g.strokeEllipse(circle(c, R), Theme::border(), 1.2f);
        for (int k = 0; k < 3; ++k) {
            double t = a + double(k) * 2 * juce::MathConstants<double>::pi / 3;
            Pt wc { c.x + R * 0.6f * float(std::cos(t)), c.y + R * 0.6f * float(std::sin(t)) };
            g.strokeEllipse(circle(wc, R * 0.25f), Theme::dim().withMultipliedAlpha(0.85f), 1);
        }
        g.fillEllipse(circle(c, hub), Theme::box());
        g.strokeEllipse(circle(c, hub), Theme::dim(), 1);
        juce::Path teeth;
        for (int k = 0; k < 3; ++k) {
            double t = a + double(k) * 2 * juce::MathConstants<double>::pi / 3 + juce::MathConstants<double>::pi / 3;
            teeth.startNewSubPath(c.x + hub * 0.35f * float(std::cos(t)), c.y + hub * 0.35f * float(std::sin(t)));
            teeth.lineTo(c.x + hub * 0.9f * float(std::cos(t)), c.y + hub * 0.9f * float(std::sin(t)));
        }
        g.stroke(teeth, Theme::dim(), 1.6f);
    }
    g.fillEllipse(circle(guide, 3), Theme::fill());
    g.fillRounded(Rect(head.x - 8, head.y - 1, 16, 8), 2, st == 2 ? Theme::rec : Theme::dim());
    g.fillEllipse(circle(cap, 2.5f), Theme::text());
    Pt roller { cap.x, cap.y + 5.5f };
    g.strokeEllipse(circle(roller, 4.5f), Theme::dim(), 1);
    g.line(roller, { roller.x + 4 * float(std::cos(s.c)), roller.y + 4 * float(std::sin(s.c)) }, Theme::dim(), 1);

    // VU needle between the reels
    float vr = std::max(std::min((c2.x - c1.x - 2 * R) / 2 - 2, R * 0.45f), 7.0f);
    Pt vc { w * 0.5f, cy + vr * 0.4f };
    double db = 20 * std::log10(std::max(s.vu, 1e-4));
    double frac = std::clamp((db + 30) / 33, 0.0, 1.0);
    const double pi = juce::MathConstants<double>::pi, a0 = pi * 1.2, a1 = pi * 1.8;
    auto arc = [&](double from, double to) {
        juce::Path p;
        for (int k = 0; k <= 16; ++k) {
            double t = from + (to - from) * k / 16;
            Pt q { vc.x + vr * float(std::cos(t)), vc.y + vr * float(std::sin(t)) };
            if (k == 0) p.startNewSubPath(q); else p.lineTo(q);
        }
        return p;
    };
    g.stroke(arc(a0, a0 + (a1 - a0) * 0.9), Theme::faint(), 1.5f);
    g.stroke(arc(a0 + (a1 - a0) * 0.9, a1), Theme::rec.withMultipliedAlpha(0.8f), 1.5f);
    double na = a0 + (a1 - a0) * frac;
    g.line(vc, { vc.x + (vr + 2) * float(std::cos(na)), vc.y + (vr + 2) * float(std::sin(na)) }, Theme::text(), 1);
    g.text(juce::String(v, 2) + juce::String::fromUTF8("\xc3\x97"), { vc.x, vc.y + 8 }, 8, std::abs(v) > 0.001 ? Theme::text() : Theme::dim());
    if (st == 2 && int(now * 2.5) % 2 == 0) g.fillEllipse(circle({ 8, 8 }, 3.5f), Theme::rec);
}

void vuNeedle(GC& g, Pt vc, float vr, double vu, double v) {
    double db = 20 * std::log10(std::max(vu, 1e-4));
    double frac = std::clamp((db + 30) / 33, 0.0, 1.0);
    const double pi = juce::MathConstants<double>::pi, a0 = pi * 1.2, a1 = pi * 1.8;
    auto arc = [&](double from, double to) {
        juce::Path p;
        for (int k = 0; k <= 16; ++k) {
            double t = from + (to - from) * k / 16;
            Pt q { vc.x + vr * float(std::cos(t)), vc.y + vr * float(std::sin(t)) };
            if (k == 0) p.startNewSubPath(q); else p.lineTo(q);
        }
        return p;
    };
    g.stroke(arc(a0, a0 + (a1 - a0) * 0.9), Theme::faint(), 1.5f);
    g.stroke(arc(a0 + (a1 - a0) * 0.9, a1), Theme::rec.withMultipliedAlpha(0.8f), 1.5f);
    double na = a0 + (a1 - a0) * frac;
    g.line(vc, { vc.x + (vr + 2) * float(std::cos(na)), vc.y + (vr + 2) * float(std::sin(na)) }, Theme::text(), 1);
    g.text(juce::String(v, 2) + juce::String::fromUTF8("\xc3\x97"), { vc.x, vc.y + 8 }, 8, std::abs(v) > 0.001 ? Theme::text() : Theme::dim());
}

/// Tape loop: a spliced loop of tape round two rollers, past the head; the splice and the marks on the tape go
/// round with it, so the splice passes the head just as the loop starts again.
void drawLoop(GC& g, Pt size, DSPNode* d, const juce::String& id) {
    const double pi = juce::MathConstants<double>::pi;
    float w = size.x, h = size.y;
    double pos = d->readouts[TapeLayout::posSlot], len = std::max(double(d->readouts[TapeLayout::lengthSlot]), 0.01);
    double v = d->readouts[TapeLayout::speedSlot]; int st = int(d->readouts[TapeLayout::stateSlot]);
    double level = d->readouts[TapeLayout::levelSlot];
    auto& s = reels[id];
    double now = nowSeconds();
    double dt = s.t == 0 ? 0 : std::min(now - s.t, 0.1);
    s.t = now;
    float cy = h * 0.42f;
    float rr = std::max(std::min(h * 0.32f, w * 0.13f), 6.0f);
    Pt c1 { w * 0.25f, cy }, c2 { w * 0.75f, cy };
    double D = double(c2.x - c1.x), R = double(rr) + 1.5;
    double P = 2 * D + 2 * pi * R;
    auto point = [&](double s0) -> Pt {
        double t = std::fmod(s0, P); if (t < 0) t += P;
        if (t < D) return { c1.x + float(t), cy + float(R) };
        t -= D;
        if (t < pi * R) { double a = pi / 2 - t / R; return { c2.x + float(R * std::cos(a)), cy + float(R * std::sin(a)) }; }
        t -= pi * R;
        if (t < D) return { c2.x - float(t), cy - float(R) };
        t -= D;
        double a = -pi / 2 - t / R;
        return { c1.x + float(R * std::cos(a)), cy + float(R * std::sin(a)) };
    };
    s.a += P / len * v * dt / R;
    s.vu += (std::min(level, 1.6) - s.vu) * std::min(dt * 10, 1.0);

    juce::Path loop;
    loop.startNewSubPath(point(0));
    for (int k = 1; k <= 96; ++k) loop.lineTo(point(P * double(k) / 96));
    g.stroke(loop, Theme::dim(), 1.6f);
    Pt head { w * 0.5f, cy + float(R) };
    double sHead = double(head.x - c1.x);
    double frac = std::fmod(pos / len, 1.0); if (frac < 0) frac += 1;
    double splice = sHead - frac * P;
    for (int k = 1; k < 12; ++k) g.fillEllipse(circle(point(splice + P * double(k) / 12), 1.1f), Theme::faint());
    juce::Path sp;
    sp.startNewSubPath(point(splice - 3)); sp.lineTo(point(splice)); sp.lineTo(point(splice + 3));
    g.stroke(sp, Theme::text(), 3);
    for (auto c : { c1, c2 }) {
        g.fillEllipse(circle(c, rr), Theme::row());
        g.strokeEllipse(circle(c, rr), Theme::border(), 1.2f);
        juce::Path spokes;
        for (int k = 0; k < 3; ++k) {
            double t = -s.a + double(k) * 2 * pi / 3;
            spokes.startNewSubPath(c.x + rr * 0.25f * float(std::cos(t)), c.y + rr * 0.25f * float(std::sin(t)));
            spokes.lineTo(c.x + rr * 0.85f * float(std::cos(t)), c.y + rr * 0.85f * float(std::sin(t)));
        }
        g.stroke(spokes, Theme::dim(), 1.4f);
        g.fillEllipse(circle(c, rr * 0.18f), Theme::dim());
    }
    g.fillRounded(Rect(head.x - 8, head.y + 1, 16, 7), 2, st == 2 ? Theme::rec : Theme::fill());
    Pt cap { w * 0.62f, cy + float(R) + 3 };
    g.fillEllipse(circle(cap, 2.5f), Theme::text());
    g.strokeEllipse(circle({ cap.x, cap.y + 3.5f }, 3.5f), Theme::dim(), 1);
    float vr = std::max(std::min(float(D) / 2 - rr - 6, rr * 0.7f), 7.0f);
    vuNeedle(g, { w * 0.5f, cy + vr * 0.3f }, vr, s.vu, v);
    if (st == 2 && int(now * 2.5) % 2 == 0) g.fillEllipse(circle({ w - 8, 8 }, 3.5f), Theme::rec);
}

juce::String beatsLabel(float b) {
    if (b >= 4) { int bars = int(b / 4); return bars == 1 ? juce::String("1 bar") : juce::String(bars) + " bars"; }
    return b == 1 ? juce::String("1 beat") : juce::String(int(b)) + " beats";
}

void drawStrip(GC& g, Pt size, DSPNode* d, float label) {
    double pos = d->readouts[TapeLayout::posSlot], len = d->readouts[TapeLayout::lengthSlot];
    int st = int(d->readouts[TapeLayout::stateSlot]);
    float midY = size.y / 2;
    if (len <= 0 && st != 2 && d->readouts[TapeLayout::loopSlot] < 0.5f) { g.text("drop an audio file here or press REC", { size.x / 2, midY }, 8, Theme::dim()); return; }
    g.textLeft(timeText(pos), { 4, midY }, 9, Theme::text());
    float beats = d->readouts[TapeLayout::beatsSlot];
    g.textRight(beats > 0 ? beatsLabel(beats) : timeText(len), { size.x - 4, midY }, 9, Theme::dim());
    Rect bar(label, midY - 3, size.x - 2 * label, 6);
    g.fillRounded(bar, 3, Theme::row());
    float f = len > 0 ? float(std::clamp(pos / len, 0.0, 1.0)) : 0;
    g.fillRounded(Rect(bar.getX(), bar.getY(), bar.getWidth() * f, bar.getHeight()), 3, st == 2 ? Theme::rec.withMultipliedAlpha(0.7f) : Theme::fill());
    g.fill(Rect(bar.getX() + bar.getWidth() * f - 0.75f, bar.getY() - 3, 1.5f, bar.getHeight() + 6), Theme::text());
}

class TapeDisplay : public NativeDisplay {
public:
    using NativeDisplay::NativeDisplay;
    static constexpr float label = 46;
    Rect deck(Rect r) const { return Rect(r.getX(), r.getY() + 2, r.getWidth(), r.getHeight() - 2 - 22); }
    Rect strip(Rect r) const { return Rect(r.getX(), r.getBottom() - 20, r.getWidth(), 18); }
    Rect track(Rect r) const { auto s = strip(r); return Rect(s.getX() + label, s.getY(), s.getWidth() - 2 * label, s.getHeight()); }

    std::vector<LivePart> parts(Rect r) override {
        auto* d = dsp();
        if (!d) return {};
        auto nid = id;
        return {
            part("tape", deck(r), [d] {
                float v = d->readouts[TapeLayout::speedSlot], lv = d->readouts[TapeLayout::levelSlot], st = d->readouts[TapeLayout::stateSlot];
                if (std::abs(v) > 0.0002f || lv > 0.0005f || st > 1.5f) return int64_t(nowSeconds() * 240);
                return LiveSig::q(d->readouts[TapeLayout::posSlot], 20) + LiveSig::q(d->readouts[TapeLayout::lengthSlot], 20) * 7 + int64_t(st) * 131
                     + int64_t(d->readouts[TapeLayout::loopSlot]) * 977;
            }, [d, nid, this](GC& g, Pt size) {
                drawDeck(g, size, d, nid);
                // the ports down the sides (2 points: the deck starts that far into the display)
                for (size_t i = 0; i < spec.inputs.size(); ++i) g.textLeft(spec.inputs[i], { 0, BoxLayout::tapePortY(int(i)) - 2 }, 8, Theme::dim());
                for (size_t i = 0; i < spec.outputs.size(); ++i) g.textRight(spec.outputs[i], { size.x, BoxLayout::tapePortY(int(i)) - 2 }, 8, Theme::dim());
            }, 1, true),
            part("tapebar", strip(r), [d] {
                return LiveSig::q(d->readouts[TapeLayout::posSlot], 200) + LiveSig::q(d->readouts[TapeLayout::lengthSlot], 20) * 7
                     + int64_t(d->readouts[TapeLayout::beatsSlot]) * 31 + int64_t(d->readouts[TapeLayout::loopSlot]) * 977;
            }, [d](GC& g, Pt size) { drawStrip(g, size, d, label); })
        };
    }

    void seek(Pt p, Rect r) {
        auto* d = dsp(); if (!d) return;
        double len = d->readouts[TapeLayout::lengthSlot];
        if (len <= 0) return;
        auto tr = track(r);
        tapeSeek(d, double(std::clamp((p.x - tr.getX()) / std::max(tr.getWidth(), 1.0f), 0.0f, 1.0f)) * len);
    }
    // a hand on the deck: hold to brake the tape to a stop, drag sideways to move it yourself (forwards or
    // backwards, as fast as you move), let go and the motor takes over again; double-click: play / stop
    bool onDeck = false;
    float lastX = 0; double lastT = 0, handSpeed = 0;
    bool press(Pt p, Rect r, const PointerInfo&) override {
        if (track(r).expanded(4, 0).contains(p)) { onDeck = false; seek(p, r); return true; }
        auto* d = dsp();
        if (!d || !deck(r).contains(p)) return false;
        onDeck = true;
        lastX = p.x; lastT = nowSeconds(); handSpeed = 0;
        tapeHand(d, 1, 0);
        return true;
    }
    void drag(Pt p, Rect r, const PointerInfo& info) override {
        if (!onDeck) { seek(p, r); return; }
        auto* d = dsp();
        if (!d || !info.moved) return;
        double now = nowSeconds(), dt = std::max(now - lastT, 0.004);
        double v = double(p.x - lastX) / dt / 70;           // the tape moves 70 points a second at 1× (as drawn)
        handSpeed += (v - handSpeed) * std::min(dt / 0.04, 1.0);
        lastX = p.x; lastT = now;
        tapeHand(d, 2, handSpeed);
    }
    void release(Pt, Rect, const PointerInfo& info) override {
        if (!onDeck) return;
        onDeck = false;
        auto* d = dsp();
        if (!d) return;
        tapeHand(d, 0, 0);
        if (!info.moved && info.clickCount == 2) model.fire(id, d->readouts[TapeLayout::stateSlot] >= 1 ? TapeLayout::stop : TapeLayout::play);
    }

    std::optional<std::pair<juce::String, juce::String>> help(Pt p, Rect r) override {
        if (strip(r).contains(p)) return std::make_pair(juce::String("position"), juce::String("Where the tape is, and how long what's on it lasts. Click or drag along the bar to move the tape there."));
        if (deck(r).contains(p))
            return std::make_pair(juce::String("tape"), juce::String("The tape: the reels turn with its speed and direction (wow and flutter too) and it winds from the left reel to the right (in loop mode it goes round two rollers, and the splice passes the head as the loop starts again). Hold it to brake it to a stop with your hand, drag sideways to move it yourself, forwards or backwards; let go and the motor takes over. Double-click: play / stop. The needle is the output level. Drop an audio file on the box (or a recording from rec) to put it on the tape, or press REC to record what comes in."));
        return std::nullopt;
    }
};

} // namespace

std::unique_ptr<NativeDisplay> makeTapeDisplay(AppModel& m, const PatchNode& n, const ModuleSpec& s) {
    return std::make_unique<TapeDisplay>(m, n, s);
}

} // namespace pn
