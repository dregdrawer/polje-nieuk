// five braids — a port of FiveBraids.swift: five macro-oscillator voices sharing one of 19 algorithms, a scale,
// glide and chords.
#include "Modules.h"
#include "ModulesShared.h"

namespace pn {

namespace FiveBraidsLayout {
const std::vector<std::string> algos = { "csaw", "morph", "saw/sqr", "fold", "buzz", "sqr sub", "saw sub", "swarm", "comb",
                                         "fm", "fb fm", "chaos fm", "pluck", "vosim", "vowel", "harmo", "noise", "twin pk", "toy" };
const std::vector<std::string> voiceParams = { "freq", "fine", "timbre", "colour", "level", "pan", "attack", "decay",
                                               "env → timbre", "bits", "rate" };
const std::vector<std::string> notes = { "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B" };
const std::vector<std::string> scaleNames = { "off (free)", "chromatic", "major", "minor", "dorian", "phrygian", "lydian",
                                              "mixolydian", "harm. minor", "major pent.", "minor pent.", "blues", "whole tone",
                                              "octaves", "fifths" };
static const std::vector<std::vector<int>> scales = {
    {}, { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 }, { 0, 2, 4, 5, 7, 9, 11 }, { 0, 2, 3, 5, 7, 8, 10 },
    { 0, 2, 3, 5, 7, 9, 10 }, { 0, 1, 3, 5, 7, 8, 10 }, { 0, 2, 4, 6, 7, 9, 11 }, { 0, 2, 4, 5, 7, 9, 10 },
    { 0, 2, 3, 5, 7, 8, 11 }, { 0, 2, 4, 7, 9 }, { 0, 3, 5, 7, 10 }, { 0, 3, 5, 6, 7, 10 },
    { 0, 2, 4, 6, 8, 10 }, { 0 }, { 0, 7 } };
const std::vector<Chord> chords = {
    { "maj", { 4, 7 } }, { "min", { 3, 7 } }, { "5", { 7 } }, { "sus2", { 2, 7 } }, { "sus4", { 5, 7 } }, { "aug", { 4, 8 } },
    { "dim", { 3, 6 } }, { "6", { 4, 7, 9 } }, { "m6", { 3, 7, 9 } }, { "7", { 4, 7, 10 } }, { "maj7", { 4, 7, 11 } },
    { "m7", { 3, 7, 10 } }, { "mMaj7", { 3, 7, 11 } }, { "m7♭5", { 3, 6, 10 } }, { "dim7", { 3, 6, 9 } },
    { "7sus4", { 5, 7, 10 } }, { "add9", { 4, 7, 14 } }, { "madd9", { 3, 7, 14 } }, { "6/9", { 4, 7, 9, 14 } },
    { "9", { 4, 7, 10, 14 } }, { "maj9", { 4, 7, 11, 14 } }, { "m9", { 3, 7, 10, 14 } }, { "7♭9", { 4, 7, 10, 13 } },
    { "7♯9", { 4, 7, 10, 15 } }, { "11", { 7, 10, 14, 17 } }, { "m11", { 3, 10, 14, 17 } }, { "13", { 4, 10, 14, 21 } },
    { "maj7♯11", { 4, 7, 11, 18 } }, { "quartal", { 5, 10, 15, 20 } }, { "so what", { 5, 10, 15, 19 } },
    { "cluster", { 1, 2, 3, 4 } }, { "octaves", { 12, 19, 24, 31 } } };

std::vector<int> chordOffsets(int c) {
    const auto& iv = chords[size_t(std::clamp(c, 0, int(chords.size()) - 1))].iv;
    std::vector<int> tones = iv, all = { 0 };
    all.insert(all.end(), iv.begin(), iv.end());
    int k = 0;
    while (tones.size() < 4) { tones.push_back(all[size_t(k % int(all.size()))] + 12 * (1 + k / int(all.size()))); ++k; }
    std::sort(tones.begin(), tones.end());
    return { -12, tones[0], tones[1], tones[2], tones[3] };
}

float note(int v, float freq, int root, int scale, int chord, int croot, int coct, float cv) {
    if (chord > 0) return float(48 + croot + 12 * coct + chordOffsets(chord - 1)[size_t(v)]) + cv;
    float m = 48 + float(root) + freq + cv;
    const auto& sc = scales[size_t(std::clamp(scale, 0, int(scales.size()) - 1))];
    if (!sc.empty()) {
        float best = std::round(m), bd = 99;
        for (int k = int(std::floor(m)) - 12; k <= int(std::ceil(m)) + 12; ++k) {
            int pc = ((k - root) % 12 + 12) % 12;
            if (std::find(sc.begin(), sc.end(), pc) != sc.end() && std::abs(float(k) - m) < bd) { bd = std::abs(float(k) - m); best = float(k); }
        }
        m = best;
    }
    return m;
}
}

namespace {
constexpr float kPi = 3.14159265358979f, kTau = 2 * kPi;
const float vowels[5][3] = { { 730, 1090, 2440 }, { 530, 1840, 2480 }, { 270, 2290, 3010 }, { 570, 840, 2410 }, { 300, 870, 2240 } };
const float ratios[8] = { 0.5f, 1, 1.5f, 2, 3, 4, 5, 7 };

struct BSVF {
    float a = 0, b = 0, lp = 0, bp = 0;
    void run(float x, float fc0, float q, float sr) {
        float fc = std::min(std::max(fc0, 1.0f), sr * 0.45f);
        float g = std::tan(kPi * fc / sr), k = 1 / q, a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2;
        float v3 = x - b, v1 = a1 * a + a2 * v3, v2 = b + a2 * a + a3 * v3;
        a = 2 * v1 - a; b = 2 * v2 - b;
        lp = v2; bp = v1;
    }
};

struct Voice {
    float p = 0, p2 = 0, sub = 0;
    float sw[7];
    BSVF f1, f2, f3;
    std::vector<float> buf = std::vector<float>(8192, 0.0f);
    int w = 0;
    float fb = 0, x = 0.5f, hp = 0;
    float env = 1; int stage = 3, hold = 0, cnt = 0; float held = 0, rh = 0;
    float lastHz = 0, lh = std::log2(110.0f), hz = 110;
    float t = 0.5f, c = 0.5f;
    bool pluck = false;
    EdgeDetector trigEdge;
    int count = 0;
    float on = 1, onTarget = 1;      // switched off / on: faded over a few ms
    float targetHz = 110, timbre = 0.5f, colour = 0.5f, level = 0.8f;
    float gl = 0.7f, gr = 0.7f, attack = 0.001f, decay = 1; bool drone = true;
    float envAmt = 0, bits = 16; int rate = 1;
    uint32_t rng;
    explicit Voice(uint32_t seed) : rng(seed) { for (int k = 0; k < 7; ++k) sw[k] = float(k) / 7; }
    float rand() { rng = rng * 1664525u + 1013904223u; return float(rng >> 8) / float(1 << 24) * 2 - 1; }
    void trig() { stage = 1; pluck = true; ++count; }
};

inline float blep(float t0, float dt) {
    if (t0 < dt) { float t = t0 / dt; return t + t - t * t - 1; }
    if (t0 > 1 - dt) { float t = (t0 - 1) / dt; return t * t + t + t + 1; }
    return 0;
}
inline float saw(float p, float dt) { return 2 * p - 1 - blep(p, dt); }
inline float sqr(float p, float dt, float pw) { return (p < pw ? 1.0f : -1.0f) + blep(p, dt) - blep(std::fmod(p - pw + 1, 1.0f), dt); }
inline float tri(float p) { return p < 0.5f ? 4 * p - 1 : 3 - 4 * p; }
inline float morphWave(int k, float p, float dt) {
    switch (k) { case 0: return tri(p); case 1: return saw(p, dt); case 2: return sqr(p, dt, 0.5f); default: return sqr(p, dt, 0.12f); }
}
}

struct FiveBraidsNode::Impl {
    std::vector<Voice> v;
    int algo = 0;
    float m = 0.7f, gk = 0.003f, sr;
    explicit Impl(double s) : sr(float(s)) { for (int k = 0; k < FiveBraidsLayout::voices; ++k) v.emplace_back(uint32_t(12345 + k * 7919)); }

    void pluckFill(Voice& s) {
        int L = int(std::min(8190.0f, sr / s.hz));
        float lp = 0, a = 0.05f + s.c * 0.95f;
        for (int i = 0; i < L + 2; ++i) { lp += a * (s.rand() - lp); s.buf[size_t((s.w - i + 8192) & 8191)] = lp; }
        s.pluck = false;
    }
    float envelope(Voice& s) {
        if (s.stage == 1) {
            s.env += 1 / (s.attack * sr);
            if (s.env >= 1) { s.env = 1; s.stage = s.drone ? 3 : 2; }
        } else if (s.stage == 2) {
            s.env *= std::exp(-5 / (s.decay * sr));
            if (s.env < 1e-4f) { s.env = 0; s.stage = 0; }
        } else if (s.stage == 3 && !s.drone) s.stage = 2;
        return s.env;
    }
    float tick(Voice& s) {
        s.lh += (std::log2(s.targetHz) - s.lh) * gk;
        s.hz = std::exp2(s.lh);
        float e = envelope(s);
        s.t += (std::min(1.0f, std::max(0.0f, s.timbre + s.envAmt * e)) - s.t) * 0.002f;
        s.c += (s.colour - s.c) * 0.002f;
        float t = s.t, c = s.c, f = s.hz, dt = std::min(f / sr, 0.49f), p = s.p;
        float o = 0;
        auto& buf = s.buf;
        switch (algo) {
        case 0: o = saw(p, dt); if (p < t * 0.5f) o = -1 + (c * 2 - 1) * 0.8f; break;
        case 1: {
            float mm = t * 3; int a = int(std::min(mm, 2.999f)); float fr = mm - float(a);
            float w0 = morphWave(a, p, dt), w1 = morphWave(a + 1, p, dt);
            s.f1.run(w0 * (1 - fr) + w1 * fr, 40 * std::pow(500.0f, c), 1.8f, sr); o = s.f1.lp; break;
        }
        case 2: o = saw(p, dt) * (1 - c) + sqr(p, dt, 0.5f - t * 0.45f) * c; break;
        case 3: { float src = std::sin(kTau * p) * (1 - c) + tri(p) * c; o = std::sin(src * (1 + t * 9) * kPi / 2); break; }
        case 4: {
            int n = std::max(1, std::min({ 32, int(1 + t * 31), int(0.45f / dt) }));
            float sum = 0, wt = 0;
            for (int k = 1; k <= n; ++k) { float a = std::pow(float(k), -c * 2); sum += a * std::cos(kTau * float(k) * p); wt += a; }
            o = sum / wt; break;
        }
        case 5: o = sqr(p, dt, 0.5f - t * 0.45f) * 0.7f + c * 0.7f * sqr(s.sub, dt / 2, 0.5f); break;
        case 6: o = saw(p, dt) * 0.7f + c * 0.7f * saw(s.sub, dt / 2); break;
        case 7: {
            for (int k = 0; k < 7; ++k) {
                float d = dt * (1 + float(k - 3) * t * 0.025f);
                s.sw[k] = std::fmod(s.sw[k] + d, 1.0f);
                o += saw(s.sw[k], d);
            }
            o /= 3;
            float a = std::exp(-kTau * (20 + c * c * 3000) / sr);
            s.hp = a * s.hp + (1 - a) * o; o -= s.hp; break;
        }
        case 8: {
            float x = saw(p, dt) * 0.5f, D = std::max(2.0f, (0.05f + t * 0.95f) / dt);
            float r = std::fmod(float(s.w) - D + 8192, 8192.0f); int i = int(r); float fr = r - float(i);
            float d = buf[size_t(i & 8191)] * (1 - fr) + buf[size_t((i + 1) & 8191)] * fr;
            o = x + (c * 1.9f - 0.95f) * d;
            buf[size_t(s.w)] = std::tanh(o); s.w = (s.w + 1) & 8191;
            o *= 1.4f; break;
        }
        case 9: {
            float r = ratios[std::min(7, int(c * 8))];
            s.p2 = std::fmod(s.p2 + dt * r, 1.0f);
            o = std::sin(kTau * p + t * 8 * std::sin(kTau * s.p2)); break;
        }
        case 10: {
            s.p2 = std::fmod(s.p2 + dt, 1.0f);
            float mm = std::sin(kTau * s.p2 + t * 1.6f * s.fb); s.fb = mm;
            o = std::sin(kTau * p + c * 6 * mm); break;
        }
        case 11: {
            if (++s.cnt >= 64) { s.cnt = 0; s.x = (3.5f + t * 0.5f) * s.x * (1 - s.x); }
            s.p2 = std::fmod(s.p2 + dt * (0.5f + s.x * 2), 1.0f);
            o = std::sin(kTau * p + c * 8 * std::sin(kTau * s.p2)); break;
        }
        case 12: {
            if (s.pluck || std::abs(s.lastHz - s.targetHz) > 0.5f) {
                s.lastHz = s.targetHz; s.hz = s.targetHz; s.lh = std::log2(s.hz);
                if (s.pluck || s.stage != 0) pluckFill(s);
            }
            float L = std::min(8190.0f, 1 / dt);
            float r = std::fmod(float(s.w) - L + 8192, 8192.0f); int i = int(r); float fr = r - float(i);
            float a = buf[size_t(i & 8191)] * (1 - fr) + buf[size_t((i + 1) & 8191)] * fr;
            float b = buf[size_t((i + 1) & 8191)] * (1 - fr) + buf[size_t((i + 2) & 8191)] * fr;
            o = (a + b) * 0.5f * (0.985f + t * 0.0149f);
            buf[size_t(s.w)] = o; s.w = (s.w + 1) & 8191;
            o *= 1.5f; break;
        }
        case 13: {
            float env = (1 - p) * (1 - p), F1 = 200 + t * 1800, F2 = 500 + c * 3000;
            o = (std::sin(kTau * p * F1 / f) + std::sin(kTau * p * F2 / f)) * env * 0.6f; break;
        }
        case 14: {
            float x = saw(p, dt), vv = t * 4; int a = std::min(3, int(vv)); float fr = vv - float(a), sh = 0.7f + c * 0.8f;
            const float* A = vowels[a]; const float* B = vowels[a + 1];
            s.f1.run(x, (A[0] * (1 - fr) + B[0] * fr) * sh, 8, sr);
            s.f2.run(x, (A[1] * (1 - fr) + B[1] * fr) * sh, 10, sr);
            s.f3.run(x, (A[2] * (1 - fr) + B[2] * fr) * sh, 12, sr);
            o = (s.f1.bp + s.f2.bp * 0.6f + s.f3.bp * 0.4f) * 1.6f; break;
        }
        case 15: {
            float k0 = 1 + t * 15, wd = 0.5f + c * 6, sum = 0, wt = 0;
            for (int k = 1; k <= 16 && float(k) * dt < 0.45f; ++k) {
                float a = std::exp(-(float(k) - k0) * (float(k) - k0) / (2 * wd * wd));
                sum += a * std::sin(kTau * float(k) * p); wt += a;
            }
            o = wt > 0 ? sum / std::sqrt(wt * 4) : 0; break;
        }
        case 16: s.f1.run(s.rand(), f * (0.25f + t * 8), 0.6f + c * 15, sr); o = s.f1.lp * 0.8f; break;
        case 17: {
            float n = s.rand(), q = 2 + t * 60;
            s.f1.run(n, f, q, sr); s.f2.run(n, f * (1 + c * 3), q, sr);
            o = (s.f1.bp + s.f2.bp) * std::sqrt(q) * 0.3f; break;
        }
        default:
            if (++s.cnt >= 1 + int(t * t * 40)) { s.cnt = 0; s.held = float(int(p * 255) ^ int(c * 255)) / 127.5f - 1; }
            o = s.held * 0.7f;
        }
        s.p = std::fmod(p + dt, 1.0f);
        s.sub = std::fmod(s.sub + dt / 2, 1.0f);
        if (s.bits < 15.99f) { float q = std::exp2(s.bits); o = std::round(o * q) / q; }
        if (s.rate > 1) { if (++s.hold >= s.rate) { s.hold = 0; s.rh = o; } o = s.rh; }
        float vca = algo == 12 ? (s.stage != 0 ? 1 : std::max(e, 0.0f)) : e;
        s.on += (s.onTarget - s.on) * 0.003f;
        return o * vca * s.level * s.level * s.on;
    }
};

FiveBraidsNode::FiveBraidsNode(const ModuleSpec& s, double sr) : DSPNode(s, sr), impl(std::make_unique<Impl>(sr)) {}
FiveBraidsNode::~FiveBraidsNode() = default;

void FiveBraidsNode::process(int frames, const float* const* in, uint64_t con, ProcessContext&) {
    namespace L = FiveBraidsLayout;
    auto& m = *impl;
    int newAlgo = clampIndex(params[0], int(L::algos.size()));
    if (newAlgo != m.algo) {
        m.algo = newAlgo;
        for (auto& s : m.v) { std::fill(s.buf.begin(), s.buf.end(), 0.0f); s.lastHz = 0; }
    }
    float master = params[3];
    int root = clampIndex(params[4], 12), scale = clampIndex(params[5], int(L::scaleNames.size()));
    float glide = params[6] * 0.001f;
    m.gk = glide < 0.002f ? 0.003f : 1 - std::exp(-1 / (glide * m.sr));
    int chord = clampIndex(params[7], int(L::chords.size()) + 1), croot = clampIndex(params[8], 12);
    int coct = int(std::round(params[9]));
    float octave = L::octIndex < int(params.size()) ? 12 * std::round(params[size_t(L::octIndex)]) : 0.0f;
    bool hasPitch = isConnected(con, 0), hasTrig = isConnected(con, 1);
    int np = hasPitch ? std::max(inVoices[0], 1) : 1;
    for (int k = 0; k < L::voices; ++k) {
        auto& s = m.v[size_t(k)];
        int b = L::base(k);
        float n;
        if (hasPitch && np > 1) n = 60 + cvSemitones(voice(in[0], k % np)[frames - 1]);
        else n = L::note(k, params[size_t(b)], root, scale, chord, croot, coct, hasPitch ? cvSemitones(in[0][frames - 1]) : 0);
        n += octave;
        float own = isConnected(con, 2 + k) ? cvSemitones(in[2 + k][frames - 1]) : 0.0f;   // the voice's own pitch inlet
        n += own;
        readouts[size_t(15 + k)] = own;                                              // the freq fader shows it
        if (chord == 0 || np > 1) n += params[size_t(b + 1)];   // a chord plays its own notes: fine tune would pull a voice off it
        readouts[size_t(k)] = n;
        s.targetHz = 440 * std::exp2((n - 69) / 12);
        s.timbre = params[size_t(b + 2)]; s.colour = params[size_t(b + 3)]; s.level = params[size_t(b + 4)];
        float a = (params[size_t(b + 5)] + 1) * 0.5f * kPi / 2;
        s.gl = std::cos(a); s.gr = std::sin(a);
        s.attack = std::max(params[size_t(b + 6)], 1.0f) * 0.001f;
        s.drone = params[size_t(b + 7)] >= 4990;
        s.decay = std::max(params[size_t(b + 7)], 10.0f) * 0.001f;
        s.envAmt = params[size_t(b + 8)];
        s.bits = params[size_t(b + 9)];
        s.rate = std::max(int(std::round(params[size_t(b + 10)])), 1);
        if (consumeTrigger(L::trigIndex(k))) s.trig();
        s.onTarget = params[size_t(L::onIndex(k))] > 0.5f ? 1.0f : 0.0f;
    }
    float* oL = out(0); float* oR = out(1);
    const float* trigIn = in[1];
    uint64_t own = patchedOutputs >> 2;
    for (int i = 0; i < frames; ++i) {
        if (hasTrig && m.v[0].trigEdge.rising(trigIn[i])) for (auto& s : m.v) s.trig();
        m.m += (master - m.m) * 0.001f;
        float l = 0, r = 0;
        float g = m.m * m.m * 0.45f;
        for (int k = 0; k < L::voices; ++k) {
            auto& s = m.v[size_t(k)];
            float o = m.tick(s);
            // a voice whose own outlet is patched plays there (mono, before its pan) instead of in the mix
            if (own & (uint64_t(1) << k)) { out(2 + k)[i] = std::tanh(o * g * 1.4f); continue; }
            l += o * s.gl; r += o * s.gr;
        }
        oL[i] = std::tanh(l * g); oR[i] = std::tanh(r * g);
    }
    for (int k = 0; k < L::voices; ++k) {
        auto& s = m.v[size_t(k)];
        readouts[size_t(5 + k)] = (m.algo == 12 && s.stage != 0 ? 1 : s.env) * s.level * s.onTarget;
        readouts[size_t(10 + k)] = float(s.count % 1000000);
    }
}

Factory factoryBraids5(const std::string& k) {
    if (k == "fivebraids") return make<FiveBraidsNode>();
    if (k == "fiveplaits") return make<FivePlaitsNode>();
    return nullptr;
}

} // namespace pn
