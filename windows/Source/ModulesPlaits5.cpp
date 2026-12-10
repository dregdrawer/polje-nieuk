// five plaits — a port of FivePlaits.swift: five voices sharing one of 16 macro-oscillator engines (harmonics,
// timbre and morph on each, a low-pass gate after it) with five braids' scale, glide and chords.
#include "Modules.h"
#include "ModulesShared.h"

namespace pn {

namespace FivePlaitsLayout {
const std::vector<std::string> algos = { "va", "waveshape", "fm", "formant", "harmonic", "wavetable", "chords", "speech",
                                         "swarm", "noise", "particle", "string", "modal", "kick", "snare", "hihat" };
const std::vector<std::string> voiceParams = { "freq", "fine", "timbre", "morph", "level", "pan", "attack", "decay",
                                               "env → timbre", "harmonics", "lpg colour" };
}

namespace {
constexpr float kPi = 3.14159265358979f, kTau = 2 * kPi;
const float vowels[5][3] = { { 730, 1090, 2440 }, { 530, 1840, 2480 }, { 270, 2290, 3010 }, { 570, 840, 2410 }, { 300, 870, 2240 } };
const float ratios[8] = { 0.5f, 1, 1.5f, 2, 3, 4, 5, 7 };
const float pchords[11][4] = { { 0, 12, 19, 24 }, { 0, 7, 12, 19 }, { 0, 5, 7, 12 }, { 0, 3, 7, 10 }, { 0, 3, 7, 14 },
                               { 0, 3, 10, 14 }, { 0, 3, 10, 17 }, { 0, 4, 9, 14 }, { 0, 4, 11, 14 }, { 0, 4, 7, 11 }, { 0, 4, 7, 12 } };
const float metal[6] = { 1, 1.342f, 1.2312f, 1.6532f, 1.9523f, 2.1523f };
const float bar[4] = { 1, 2.756f, 5.404f, 8.933f };

/// a state-variable filter whose coefficients are set apart from running it
struct PSVF {
    float k = 1, a1 = 0, a2 = 0, a3 = 0, ic1 = 0, ic2 = 0, lp = 0, bp = 0;
    void set(float fc0, float q, float sr) {
        float fc = std::min(std::max(fc0, 1.0f), sr * 0.45f);
        float g = std::tan(kPi * fc / sr);
        k = 1 / q; a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2;
    }
    void run(float x) {
        float v3 = x - ic2, v1 = a1 * ic1 + a2 * v3, v2 = ic2 + a2 * ic1 + a3 * v3;
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2;
        lp = v2; bp = v1;
    }
    float hp(float x) const { return x - k * bp - lp; }
};

struct PVoice {
    float p = 0, p2 = 0;
    float ph[8];
    PSVF f1, f2, f3, lpg, modes[4];
    std::vector<float> buf = std::vector<float>(8192, 0.0f);
    int w = 0;
    float fb = 0, hp = 0, pf = 1, pe = 0, amp = 0, exc = 0;
    float env = 1; int stage = 3; int64_t cnt = 0;
    float lastHz = 0, lh = std::log2(110.0f), hz = 110;
    float t = 0.5f, m = 0.5f, h = 0.5f;
    bool pluck = false;
    EdgeDetector trigEdge;
    int count = 0;
    float on = 1, onTarget = 1;
    float targetHz = 110, timbre = 0.5f, morph = 0.5f, harm = 0.5f, colour = 0.5f, level = 0.8f;
    float gl = 0.7f, gr = 0.7f, attack = 0.001f, decay = 1; bool drone = true; float envAmt = 0;
    uint32_t rng;
    explicit PVoice(uint32_t seed) : rng(seed) { for (int k = 0; k < 8; ++k) ph[k] = float(k) / 8; }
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
/// the wavetable's eight waves: sine, triangle, saw, square, narrow pulse, folded sine, sine cubed, half sine
inline float table(int k, float p, float dt) {
    switch (k) {
    case 0: return std::sin(kTau * p);
    case 1: return tri(p);
    case 2: return saw(p, dt);
    case 3: return sqr(p, dt, 0.5f);
    case 4: return sqr(p, dt, 0.2f);
    case 5: return std::sin(std::sin(kTau * p) * 2.5f);
    case 6: { float s = std::sin(kTau * p); return s * s * s; }
    default: return std::max(std::sin(kTau * p), 0.0f) * 2 - 0.64f;
    }
}
}

struct FivePlaitsNode::Impl {
    std::vector<PVoice> v;
    int algo = 0;
    float m = 0.7f, gk = 0.003f, sr, kPitch;
    explicit Impl(double s) : sr(float(s)), kPitch(std::exp(-1 / (0.012f * float(s)))) {
        for (int k = 0; k < FiveBraidsLayout::voices; ++k) v.emplace_back(uint32_t(54321 + k * 7919));
    }
    float ring(float morph, float shortest, float longest) const { return std::exp(-5 / ((shortest + morph * morph * longest) * sr)); }

    void pluckFill(PVoice& s) {
        int L = int(std::min(8190.0f, sr / s.hz));
        float lp = 0, a = 0.05f + s.t * 0.95f;
        for (int i = 0; i < L + 2; ++i) { lp += a * (s.rand() - lp); s.buf[size_t((s.w - i + 8192) & 8191)] = lp; }
    }

    float envelope(PVoice& s) {
        if (s.stage == 1) {
            s.env += 1 / (s.attack * sr);
            if (s.env >= 1) { s.env = 1; s.stage = s.drone ? 3 : 2; }
        } else if (s.stage == 2) {
            s.env *= std::exp(-5 / (s.decay * sr));
            if (s.env < 1e-4f) { s.env = 0; s.stage = 0; }
        } else if (s.stage == 3 && !s.drone) {
            s.stage = 2;
        }
        return s.env;
    }

    float tick(PVoice& s) {
        s.lh += (std::log2(s.targetHz) - s.lh) * gk;
        s.hz = std::exp2(s.lh);
        float e = envelope(s);
        s.t += (std::min(1.0f, std::max(0.0f, s.timbre + s.envAmt * e)) - s.t) * 0.002f;
        s.m += (s.morph - s.m) * 0.002f;
        s.h += (s.harm - s.h) * 0.002f;
        float t = s.t, mo = s.m, h = s.h, f = s.hz, dt = std::min(f / sr, 0.49f), p = s.p;
        bool strike = s.pluck;
        float o = 0;
        switch (algo) {
        case 0: {   // va
            float r = std::exp2((h * 2 - 1) * 12 / 12), d2 = std::min(dt * r, 0.49f);
            s.p2 = std::fmod(s.p2 + d2, 1.0f);
            float o2 = saw(s.p2, d2) * (1 - mo) + tri(s.p2) * mo;
            o = (sqr(p, dt, 0.5f - t * 0.45f) + o2) * 0.5f;
            break;
        }
        case 1: {   // waveshape
            float x = tri(p) + (mo - 0.5f) * 0.8f, drive = 1 + t * 8;
            o = std::sin(x * drive * kPi / 2) * (1 - h) + std::tanh(x * drive) * h;
            break;
        }
        case 2: {   // fm
            float r = ratios[std::min(7, int(h * 8))];
            s.p2 = std::fmod(s.p2 + dt * r, 1.0f);
            float mm = std::sin(kTau * s.p2 + mo * 1.5f * s.fb); s.fb = mm;
            o = std::sin(kTau * p + t * 6 * mm);
            break;
        }
        case 3: {   // formant
            float F1 = 200 + t * 2000, F2 = F1 * (1 + h * 3), env = std::pow(1 - p, 1 + mo * 6);
            o = (std::sin(kTau * p * F1 / f) + 0.6f * std::sin(kTau * p * F2 / f)) * env * 1.6f;
            break;
        }
        case 4: {   // harmonic
            float k0 = 1 + t * 15, wd = 0.5f + mo * 6, sum = 0, wt = 0;
            for (int k = 1; k <= 16 && float(k) * dt < 0.45f; ++k) {
                float a = std::exp(-(float(k) - k0) * (float(k) - k0) / (2 * wd * wd));
                if (k % 2 == 0) a *= 1 - h;
                sum += a * std::sin(kTau * float(k) * p); wt += a;
            }
            o = wt > 0 ? sum / std::sqrt(wt) : 0;
            break;
        }
        case 5: {   // wavetable
            float warp = std::exp2((mo - 0.5f) * 3), q = std::pow(p, warp);
            float pos = t * 7; int a = int(std::min(pos, 6.999f)); float fr = pos - float(a);
            float x = table(a, q, dt) * (1 - fr) + table(a + 1, q, dt) * fr;
            s.f1.set(f * (1 + h * h * 40), 0.7f, sr); s.f1.run(x); o = s.f1.lp;
            break;
        }
        case 6: {   // chords
            const float* iv = pchords[std::min(10, int(h * 11))];
            int inv = int(t * 4.999f);
            for (int k = 0; k < 4; ++k) {
                float st = iv[k] + (k < inv ? 12.0f : 0.0f), d = std::min(dt * std::exp2(st / 12), 0.49f);
                s.ph[k] = std::fmod(s.ph[k] + d, 1.0f);
                o += saw(s.ph[k], d) * (1 - mo) + sqr(s.ph[k], d, 0.5f) * mo;
            }
            o *= 1.0f;
            break;
        }
        case 7: {   // speech
            float x = saw(p, dt) * (1 - h * h) + s.rand() * h * h, vv = t * 4;
            int a = std::min(3, int(vv)); float fr = vv - float(a), sh = 0.7f + mo * 0.8f;
            const float* A = vowels[a]; const float* B = vowels[a + 1];
            s.f1.set((A[0] * (1 - fr) + B[0] * fr) * sh, 8, sr); s.f1.run(x);
            s.f2.set((A[1] * (1 - fr) + B[1] * fr) * sh, 10, sr); s.f2.run(x);
            s.f3.set((A[2] * (1 - fr) + B[2] * fr) * sh, 12, sr); s.f3.run(x);
            o = (s.f1.bp + s.f2.bp * 0.6f + s.f3.bp * 0.4f) * 0.45f;
            break;
        }
        case 8: {   // swarm
            for (int k = 0; k < 8; ++k) {
                float d = std::min(dt * (1 + float(k) * 0.143f * t * 0.2f - t * 0.1f) * (k >= 4 ? 1 + h : 1.0f), 0.49f);
                s.ph[k] = std::fmod(s.ph[k] + d, 1.0f);
                o += saw(s.ph[k], d);
            }
            o /= 1.75f;
            float a = std::exp(-kTau * (20 + mo * mo * 3000) / sr);
            s.hp = a * s.hp + (1 - a) * o; o -= s.hp;
            break;
        }
        case 9: {   // noise
            float n = s.rand(), q = 0.6f + mo * 15;
            s.f1.set(f * (0.25f + t * 8), q, sr); s.f1.run(n);
            float hp = s.f1.hp(n);
            o = (h < 0.5f ? s.f1.lp + (s.f1.bp - s.f1.lp) * h * 2 : s.f1.bp + (hp - s.f1.bp) * (h - 0.5f) * 2) * 0.8f;
            break;
        }
        case 10: {  // particle
            s.cnt += 1;
            if (s.rand() > 1 - t * t * 0.02f) {
                s.exc = s.rand();
                s.pf = std::exp2(s.rand() * h * 2);
                s.f1.set(f * s.pf, 4 + mo * mo * 200, sr);
            } else if (s.cnt == 1) {
                s.f1.set(f * s.pf, 4 + mo * mo * 200, sr);
            }
            s.f1.run(s.exc); s.exc = 0;
            o = s.f1.bp * 10;
            break;
        }
        case 11: {  // string
            if (strike || std::abs(s.lastHz - s.targetHz) > 0.5f) {
                bool first = s.lastHz == 0;
                s.lastHz = s.targetHz; s.hz = s.targetHz; s.lh = std::log2(s.hz);
                if (strike || first || s.amp > 0.01f) { pluckFill(s); s.amp = 1; }
            }
            float L = std::min(8190.0f, sr / s.hz);
            float r = std::fmod(float(s.w) - L + 8192, 8192.0f); int i = int(r); float fr = r - float(i);
            float a = s.buf[size_t(i & 8191)] * (1 - fr) + s.buf[size_t((i + 1) & 8191)] * fr;
            float b = s.buf[size_t((i + 1) & 8191)] * (1 - fr) + s.buf[size_t((i + 2) & 8191)] * fr;
            float lw = 0.5f - h * 0.4f, loss = 0.98f + mo * 0.0199f;
            o = (a * (1 - lw) + b * lw) * loss;
            s.buf[size_t(s.w)] = o; s.w = (s.w + 1) & 8191;
            s.amp *= ring(mo, 0.2f, 6);
            o *= 3;
            break;
        }
        case 12: {  // modal
            if (s.cnt % 32 == 0)
                for (int k = 0; k < 4; ++k) {
                    float ratio = float(k + 1) * (1 - h) + bar[k] * h;
                    s.modes[k].set(f * ratio, 20 + mo * mo * 800, sr);
                }
            s.cnt += 1;
            if (strike || s.lastHz == 0) { s.exc = 1; s.amp = 1; s.lastHz = s.targetHz; }
            float x = s.exc * (s.rand() * t + (1 - t)); s.exc *= 0.6f + t * 0.35f;
            for (int k = 0; k < 4; ++k) { s.modes[k].run(x); o += s.modes[k].bp / float(k + 1); }
            o *= 10;
            s.amp *= ring(mo, 0.1f, 4);
            break;
        }
        case 13: {  // kick
            if (strike) { s.amp = 1; s.pe = 1; s.p = 0; }
            s.pe *= kPitch;
            float d = std::min(dt * (1 + s.pe * h * 8), 0.49f), drive = 1 + t * 6;
            o = std::tanh(std::sin(kTau * s.p) * drive) / std::tanh(drive) * s.amp;
            s.p = std::fmod(s.p + d, 1.0f);
            s.amp *= ring(mo, 0.05f, 2);
            break;
        }
        case 14: {  // snare
            if (strike) { s.amp = 1; s.pe = 1; s.p = 0; s.p2 = 0; s.f1.set(1500 + t * 6000, 0.8f, sr); }
            s.pe *= kPitch;
            float d1 = std::min(dt * (1 + s.pe), 0.49f), d2 = std::min(dt * 1.47f * (1 + s.pe), 0.49f);
            float body = std::sin(kTau * s.p) + 0.6f * std::sin(kTau * s.p2);
            float n = s.rand(); s.f1.run(n);
            o = (body * (1 - h) + s.f1.bp * 2.5f * h) * 2 * s.amp;
            s.p = std::fmod(s.p + d1, 1.0f); s.p2 = std::fmod(s.p2 + d2, 1.0f);
            s.amp *= ring(mo, 0.04f, 1);
            break;
        }
        case 15: {  // hihat
            if (strike) { s.amp = 1; s.f1.set(f * (4 + t * 40), 0.7f, sr); }
            float mtl = 0;
            for (int k = 0; k < 6; ++k) {
                s.ph[k] = std::fmod(s.ph[k] + std::min(dt * metal[k] * 3, 0.49f), 1.0f);
                mtl += s.ph[k] < 0.5f ? 1.0f : -1.0f;
            }
            float x = mtl / 6 * (1 - h) + s.rand() * h;
            s.f1.run(x);
            o = s.f1.hp(x) * 4.5f * s.amp;
            s.amp *= ring(mo, 0.01f, 0.6f);
            break;
        }
        default: break;
        }
        s.pluck = false;
        if (algo != 13 && algo != 14) s.p = std::fmod(p + dt, 1.0f);
        float vca = 1;
        if (algo < FivePlaitsLayout::struck) {
            // the low-pass gate: colour 0 a plain VCA, 1 a filter that closes with it
            float c = s.colour;
            s.lpg.set(30 * std::pow(600.0f, e), 0.7f, sr); s.lpg.run(o);
            o += (s.lpg.lp - o) * c;
            vca = e;
        }
        s.on += (s.onTarget - s.on) * 0.003f;
        return o * vca * s.level * s.level * s.on;
    }
};

FivePlaitsNode::FivePlaitsNode(const ModuleSpec& s, double sr) : DSPNode(s, sr), impl(std::make_unique<Impl>(sr)) {}
FivePlaitsNode::~FivePlaitsNode() = default;

void FivePlaitsNode::process(int frames, const float* const* in, uint64_t con, ProcessContext&) {
    namespace L = FiveBraidsLayout;
    auto& m = *impl;
    int newAlgo = clampIndex(params[0], int(FivePlaitsLayout::algos.size()));
    if (newAlgo != m.algo) {
        m.algo = newAlgo;
        for (auto& s : m.v) { std::fill(s.buf.begin(), s.buf.end(), 0.0f); s.lastHz = 0; s.amp = 0; s.exc = 0; }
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
        float own = isConnected(con, 2 + k) ? cvSemitones(in[2 + k][frames - 1]) : 0.0f;
        n += own;
        readouts[size_t(15 + k)] = own;
        if (chord == 0 || np > 1) n += params[size_t(b + 1)];   // a chord plays its own notes: fine tune would pull a voice off it
        readouts[size_t(k)] = n;
        s.targetHz = 440 * std::exp2((n - 69) / 12);
        s.timbre = params[size_t(b + 2)]; s.morph = params[size_t(b + 3)]; s.level = params[size_t(b + 4)];
        float a = (params[size_t(b + 5)] + 1) * 0.5f * kPi / 2;
        s.gl = std::cos(a); s.gr = std::sin(a);
        s.attack = std::max(params[size_t(b + 6)], 1.0f) * 0.001f;
        s.drone = params[size_t(b + 7)] >= 4990;
        s.decay = std::max(params[size_t(b + 7)], 10.0f) * 0.001f;
        s.envAmt = params[size_t(b + 8)];
        s.harm = params[size_t(b + 9)];
        s.colour = params[size_t(b + 10)];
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
            if (own & (uint64_t(1) << k)) { out(2 + k)[i] = std::tanh(o * g * 1.4f); continue; }
            l += o * s.gl; r += o * s.gr;
        }
        oL[i] = std::tanh(l * g); oR[i] = std::tanh(r * g);
    }
    for (int k = 0; k < L::voices; ++k) {
        auto& s = m.v[size_t(k)];
        readouts[size_t(5 + k)] = (m.algo >= FivePlaitsLayout::struck ? std::min(s.amp, 1.0f) : s.env) * s.level * s.onTarget;
        readouts[size_t(10 + k)] = float(s.count % 1000000);
    }
}

} // namespace pn
