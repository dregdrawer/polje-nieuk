// tape: record into it (or drop a file on it) and play it back at any speed, forwards or backwards. Everything
// follows the speed the way real tape does: slower is lower *and* darker (the head's high-frequency loss, the head
// bump and the hiss are wavelengths on the tape, so they move with it), the motor winds down and up, and the
// transport wobbles (wow, flutter). A line-by-line port of Tape.swift: both apps render the same.
#include "ModulesTape.h"
#include "Buffers.h"

namespace pn {

namespace {

/// The interpolation kernel: a Kaiser-windowed sinc, 8 zero crossings each side, 512 steps per sample.
struct TapeSinc {
    static constexpr int zeros = 8, res = 512, count = zeros * res + 2;
    std::vector<float> t;
    TapeSinc() : t(size_t(count)) {
        const double beta = 7.0, fc = 0.92, pi = 3.14159265358979323846;
        auto i0 = [](double x) { double s = 1.0, term = 1.0; for (int k = 1; k < 32; ++k) { double h = x / (2 * double(k)); term *= h * h; s += term; } return s; };
        double i0b = i0(beta);
        for (int i = 0; i < count; ++i) {
            double x = double(i) / double(res);
            if (x >= double(zeros)) { t[size_t(i)] = 0; continue; }
            double a = pi * fc * x;
            double sinc = x == 0 ? fc : fc * std::sin(a) / a;
            double r = x / double(zeros);
            t[size_t(i)] = float(sinc * i0(beta * std::sqrt(std::max(0.0, 1 - r * r))) / i0b);
        }
    }
    static const TapeSinc& shared() { static TapeSinc s; return s; }
};

struct Coefs { float b0, b1, b2, a1, a2; };
struct TapeBiquad {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;
    float run(float x) { float y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y; }
    void set(const Coefs& c) { b0 = c.b0; b1 = c.b1; b2 = c.b2; a1 = c.a1; a2 = c.a2; }
    static constexpr double pi = 3.14159265358979323846;
    static Coefs lowpass(double f, double q, double sr) {
        double w = 2 * pi * f / sr, cw = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
        return { float((1 - cw) / 2 / a0), float((1 - cw) / a0), float((1 - cw) / 2 / a0), float(-2 * cw / a0), float((1 - al) / a0) };
    }
    static Coefs highpass(double f, double q, double sr) {
        double w = 2 * pi * f / sr, cw = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al;
        return { float((1 + cw) / 2 / a0), float(-(1 + cw) / a0), float((1 + cw) / 2 / a0), float(-2 * cw / a0), float((1 - al) / a0) };
    }
    static Coefs peak(double f, double q, double db, double sr) {
        double A = std::pow(10.0, db / 40), w = 2 * pi * f / sr, cw = std::cos(w), al = std::sin(w) / (2 * q), a0 = 1 + al / A;
        return { float((1 + al * A) / a0), float(-2 * cw / a0), float((1 - al * A) / a0), float(-2 * cw / a0), float((1 - al / A) / a0) };
    }
};

class TapeNode : public DSPNode, public SampleBufferNode {
public:
    static constexpr double pi = 3.14159265358979323846;
    TapeNode(const ModuleSpec& s, double sr) : DSPNode(s, sr), sinc(TapeSinc::shared()) {
        cap = int(sr * TapeLayout::seconds);
        bufL.reset(new float[size_t(cap)]);          // untouched pages cost nothing until recorded into
        bufR.reset(new float[size_t(cap)]);
        auto c = TapeBiquad::highpass(15, 0.7071, sr);
        dcL.set(c); dcR.set(c);
    }
    std::atomic<double> seekRequest { -1 };
    std::atomic<int> handMode { 0 }, scrubSerial { 0 };
    std::atomic<double> scrubSpeed { 0 };

    float noise() { rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5; return float(rng) / 2147483648.0f - 1; }

    /// len: the span the head runs over (wrapping there when looping); frames from `valid` on are blank tape
    void read(double p, double s, bool loop, int len, int valid, float& outL, float& outR) {
        if (len <= 0) { outL = outR = 0; return; }
        double half = double(TapeSinc::zeros) * s;
        int lo = int(std::ceil(p - half)), hi = int(std::floor(p + half));
        double step = double(TapeSinc::res) / s;
        const float* t = sinc.t.data();
        float l = 0, r = 0;
        for (int n = lo; n <= hi; ++n) {
            double x = std::abs(double(n) - p) * step;
            int xi = int(x);
            if (xi < TapeSinc::count - 1) {
                int k = n;
                if (k < 0 || k >= len) {
                    if (loop) { k %= len; if (k < 0) k += len; } else continue;
                }
                if (k < valid) {
                    float fr = float(x - double(xi));
                    float w = t[xi] + (t[xi + 1] - t[xi]) * fr;
                    l += bufL[size_t(k)] * w; r += bufR[size_t(k)] * w;
                }
            }
        }
        float g = float(1 / s);
        outL = l * g; outR = r * g;
    }

    void process(int frames, const float* const* in, uint64_t con, ProcessContext& ctx) override {
        juce::ignoreUnused(ctx);
        double sr = sampleRate;
        if (consumeTrigger(TapeLayout::clear)) { length = 0; pos = 0; recording = false; playing = false; ++version; }
        if (guard.busy()) { for (auto& o : outputs) std::fill(o.begin(), o.begin() + frames, 0.0f); return; }
        // tape loop: a spliced loop of `span` frames (free, or a number of beats at the clock's tempo)
        bool loopMode = params[TapeLayout::mode] > 0.5f;
        double beats = TapeLayout::syncBeats[clampIndex(params[TapeLayout::sync], TapeLayout::syncCount)];
        double loopSecs = beats > 0 ? beats * ctx.samplesPerBeat / sr : double(params[TapeLayout::loopTime]);
        int span = loopMode ? std::min(std::max(safeInt(loopSecs * sr), int(0.05 * sr)), cap) : length;
        if (loopMode && pos >= double(span)) pos = std::fmod(pos, double(span));
        double speedK = params[TapeLayout::speed];
        double motor = params[TapeLayout::motor];
        bool hasCV = isConnected(con, 2);
        // clocked loops: at ½×, 1×, 2× … (either way) the loop is held in time with the clock
        double l2 = std::log2(std::max(std::abs(speedK), 1e-6));
        int hand = handMode.load();
        if (hand == 2) {
            int serial = scrubSerial.load();
            if (serial != lastSerial) { lastSerial = serial; scrubTarget = std::min(std::max(scrubSpeed.load(), -4.0), 4.0); sinceScrub = 0; }
            else { sinceScrub += frames; if (double(sinceScrub) > 0.06 * sr) scrubTarget = 0; }
        }
        double brake = 1 / (0.6 * sr), scrubC = 1 - std::exp(-1 / (0.03 * sr));
        bool lockable = hand == 0 && loopMode && beats > 0 && ctx.running && !hasCV && std::abs(speedK) >= 0.24 && std::abs(l2 - std::round(l2)) < 0.01;
        auto clockPos = [&](double b) { double ph = std::fmod(b * speedK / beats, 1.0); if (ph < 0) ph += 1; return ph * double(span); };
        auto startPlaying = [&] {
            if (!loopMode) { if (length > 0) { if (!playing && pos >= double(length) - 1) pos = 0; playing = true; } return; }
            if (!playing && lockable && std::abs(motorV) < 1e-6) {
                // start ahead of where the clock says by what the motor loses winding up
                double lag = speedK * (motor > 0.005 ? std::abs(speedK) * motor / 2 : 0) * sr + speedK * 0.01 * sr;
                double p = std::fmod(clockPos(ctx.beat[0]) + lag, double(span)); if (p < 0) p += double(span);
                pos = p;
            }
            playing = true;
        };
        if (consumeTrigger(TapeLayout::rtz)) pos = 0;
        if (consumeTrigger(TapeLayout::play)) startPlaying();
        if (consumeTrigger(TapeLayout::stop)) { playing = false; if (recording) { recording = false; ++version; } }
        if (consumeTrigger(TapeLayout::rec)) {
            recording = !recording;
            if (recording) { startPlaying(); playing = true; recPrev0 = recPrev1 = 0; } else ++version;
        }
        if (double sk = seekRequest.exchange(-1); sk >= 0) pos = std::min(sk * sr, double(std::max(span - 1, 0)));

        bool loop = loopMode || params[TapeLayout::loop] > 0.5f;
        float keep = std::min(std::max(params[TapeLayout::keep], 0.0f), 1.0f);
        double wow = params[TapeLayout::wow], flutter = params[TapeLayout::flutter];
        float drive = params[TapeLayout::drive];
        double quality = double(std::min(std::max(params[TapeLayout::quality], 0.0f), 1.0f));
        float hiss = params[TapeLayout::hiss]; double age = params[TapeLayout::age];
        float level = params[TapeLayout::level], dry = params[TapeLayout::dry]; bool monitor = params[TapeLayout::monitor] > 0.5f;
        const float* inL = in[0]; const float* inR = isConnected(con, 1) ? in[1] : in[0];
        const float* cv = in[2];
        bool hasPlay = isConnected(con, 3); const float* playIn = in[3];
        bool hasRec = isConnected(con, 4); const float* recIn = in[4];
        float* oL = out(0); float* oR = out(1);

        // per block: the speed-dependent tone (k = how fast the tape moves past the head, 1 = as recorded)
        double k = recording ? 1 : std::max(std::abs(v), 0.001);
        double nyq = sr * 0.45;
        double bumpF = (35 + 75 * quality) * k;
        auto cb = TapeBiquad::peak(std::min(std::max(bumpF, 5.0), nyq), 1.0, 3.5 - 1.5 * quality, sr);
        bumpL.set(cb); bumpR.set(cb);
        auto cl = TapeBiquad::highpass(std::min(std::max(bumpF * 0.45, 3.0), nyq), 0.7071, sr);
        cutL.set(cl); cutR.set(cl);
        double wobble = 1 - age * 0.6 * (0.5 + 0.5 * std::sin(ph4));
        double hfF = std::min(std::max((4000 + 18000 * std::pow(quality, 1.5)) * k * wobble * (1 - 0.55 * age), 20.0), nyq);
        auto ch = TapeBiquad::lowpass(hfF, 0.6, sr);
        hfL.set(ch); hfR.set(ch);
        float poleC = float(1 - std::exp(-2 * pi * hfF * 1.4 / sr));
        float emphC = float(1 - std::exp(-2 * pi * std::min(2500 * k, nyq) / sr));
        float recC = float(1 - std::exp(-2 * pi * std::min(0.45 * sr * std::min(std::abs(motorV), 1.0), nyq) / sr));
        float g = 1 + drive * 8 * float(1 + (1 - quality) * 0.8), makeup = (1 + drive * 0.8f) / g;
        const float emph = 1;
        float hissAmp = hiss * 0.012f * float(0.4 + 1.2 * (1 - quality));
        // gentle at the bottom of each knob, drastic at the top: wow up to ±8 %, flutter ±1.5 %
        double wowD = 0.002 * (1 - quality) + 0.008 * wow + 0.07 * wow * wow;
        double flD = 0.0005 * (1 - quality) + 0.003 * flutter + 0.012 * flutter * flutter;
        float width = float(0.65 + 0.35 * quality);
        double rate = motor > 0.005 ? 1 / (motor * sr) : 10.0;
        double smooth = 1 - std::exp(-1 / (0.01 * sr));
        double wN = 2 * pi * 1.5 / sr, fN = 2 * pi * 30 / sr;
        double wNorm = 1 / std::sqrt(wN / 2) * 0.9, fNorm = 1 / std::sqrt(fN / 2) * 0.6;
        double dropRate = age * age * 12 / sr;
        float pk = 0;
        float* bl = bufL.get(); float* br = bufR.get();

        for (int i = 0; i < frames; ++i) {
            if (hasPlay) {
                float gt = playIn[i];
                if (!playGate && gt > 0.2f) { playGate = true; startPlaying(); }
                else if (playGate && gt < 0.1f) { playGate = false; playing = false; }
            }
            if (hasRec) {
                float gt = recIn[i];
                if (!recGate && gt > 0.2f) { recGate = true; recording = true; startPlaying(); playing = true; recPrev0 = inL[i]; recPrev1 = inR[i]; }
                else if (recGate && gt < 0.1f) { recGate = false; recording = false; ++version; }
            }
            // the motor
            double tgt = playing ? speedK : 0;
            if (hasCV) tgt *= double(std::exp2(std::min(std::max(cv[i], -0.5f), 0.5f) * 10));
            if (hand == 1) motorV += std::min(std::max(-motorV, -brake), brake);           // a hand holding the reel
            else if (hand == 2) motorV += (scrubTarget - motorV) * scrubC;                 // the tape follows the hand
            else motorV += std::min(std::max(tgt - motorV, -rate), rate);
            v += (motorV - v) * smooth;
            double av = std::abs(v);
            // wow and flutter: rates turn with the capstan, so they slow down with the tape
            double rk = std::max(av, 0.02);
            ph0 += 2 * pi * 0.55 * rk / sr; ph1 += 2 * pi * 0.9 * rk / sr;
            ph2 += 2 * pi * 6.3 * rk / sr; ph3 += 2 * pi * 11.7 * rk / sr;
            ph4 += 2 * pi * 0.4 * rk / sr;
            if (ph0 > 2 * pi) ph0 -= 2 * pi;
            if (ph1 > 2 * pi) ph1 -= 2 * pi;
            if (ph2 > 2 * pi) ph2 -= 2 * pi;
            if (ph3 > 2 * pi) ph3 -= 2 * pi;
            if (ph4 > 2 * pi) ph4 -= 2 * pi;
            double n0 = double(noise());
            wowN1 += (n0 - wowN1) * wN; wowN2 += (wowN1 - wowN2) * wN;
            flN += (double(noise()) - flN) * fN;
            double m = wowD * (0.6 * std::sin(ph0) + 0.3 * std::sin(ph1) + 0.5 * wowN2 * wNorm)
                     + flD * (0.6 * std::sin(ph2) + 0.35 * std::sin(ph3) + 0.5 * flN * fNorm);
            double ve = v * (1 + m);

            float xl = inL[i], xr = inR[i];
            float tl = 0, tr = 0;
            if (recording) {
                // a tape loop plays while it records (sound on sound): what's there before the head writes
                if (loopMode) read(pos, std::min(std::max(std::abs(ve), 1.0), 4.0), true, span, length, tl, tr);
                // write what comes in at the head, across every frame the tape moved past it
                lp0 += (xl - lp0) * recC; lp1 += (lp0 - lp1) * recC;
                lp2 += (xr - lp2) * recC; lp3 += (lp2 - lp3) * recC;
                float wl = std::abs(motorV) < 1 ? lp1 : xl, wr = std::abs(motorV) < 1 ? lp3 : xr;
                double p0 = pos, p1 = pos + ve;
                if (loopMode) {
                    // round and round the loop; new tape is blank, old tape keeps `overdub` of what was on it
                    bool fwd = p1 > p0;
                    for (int mp = fwd ? int(std::floor(p0)) + 1 : int(std::ceil(p0)) - 1; fwd ? double(mp) <= p1 : double(mp) >= p1; mp += fwd ? 1 : -1) {
                        float f = float(std::abs((double(mp) - p0) / (p1 - p0)));
                        float nl = recPrev0 + (wl - recPrev0) * f, nr = recPrev1 + (wr - recPrev1) * f;
                        int k2 = mp % span; if (k2 < 0) k2 += span;
                        if (k2 >= length) {
                            if (k2 > length) { std::fill(bl + length, bl + k2, 0.0f); std::fill(br + length, br + k2, 0.0f); }
                            bl[k2] = nl; br[k2] = nr;
                            length = k2 + 1;
                        } else { bl[k2] = bl[k2] * keep + nl; br[k2] = br[k2] * keep + nr; }
                    }
                } else if (p1 > p0) {
                    for (int mp = int(std::floor(p0)) + 1; double(mp) <= p1; ++mp) {
                        if (mp >= cap) { recording = false; ++version; break; }
                        if (mp >= 0) {
                            float f = float((double(mp) - p0) / (p1 - p0));
                            float nl = recPrev0 + (wl - recPrev0) * f, nr = recPrev1 + (wr - recPrev1) * f;
                            if (mp < length) { bl[mp] = bl[mp] * keep + nl; br[mp] = br[mp] * keep + nr; }
                            else { bl[mp] = nl; br[mp] = nr; length = mp + 1; }
                        }
                    }
                } else if (p1 < p0) {
                    for (int mp = int(std::ceil(p0)) - 1; double(mp) >= p1 && mp >= 0; --mp) {
                        if (mp < length) {
                            float f = float((p0 - double(mp)) / (p0 - p1));
                            bl[mp] = bl[mp] * keep + recPrev0 + (wl - recPrev0) * f;
                            br[mp] = br[mp] * keep + recPrev1 + (wr - recPrev1) * f;
                        }
                    }
                }
                recPrev0 = wl; recPrev1 = wr;
                if (loopMode) { double p = std::fmod(p1, double(span)); if (p < 0) p += double(span); pos = p; }
                else pos = std::max(p1, 0.0);
                if (monitor) { tl += xl; tr += xr; }
            } else if (span > 0) {
                if (av > 1e-5) {
                    read(pos, std::min(std::max(std::abs(ve), 1.0), 4.0), loop, span, length, heldL, heldR);
                    pos += ve;
                    double len = double(span);
                    if (pos >= len) { if (loop) pos -= len; else { pos = len - 1; playing = false; motorV = 0; v = 0; } }
                    else if (pos < 0) { if (loop) pos += len; else { pos = 0; playing = false; motorV = 0; v = 0; } }
                }
                tl = heldL; tr = heldR;
            }
            // clocked: nudge the loop toward where the clock says it is (slowly, so wow and flutter stay);
            // a jump (the clock restarting) puts it straight there
            if (lockable && playing && std::abs(motorV - speedK) < 1e-4) {
                double L = double(span), want = clockPos(ctx.beat[i]);
                double err = want - pos;
                if (err > L / 2) err -= L; else if (err < -L / 2) err += L;
                if (std::abs(err) > std::max(L / 8, 0.25 * sr)) pos = want;
                else pos += std::min(std::max(err * 2e-5, -0.005), 0.005);
                if (pos >= L) pos -= L; else if (pos < 0) pos += L;
            }

            // saturation: the highs pushed up into it and brought back down after, so they squash first
            preL += (tl - preL) * emphC; preR += (tr - preR) * emphC;
            float sl = preL + (tl - preL) * (1 + emph), sr2 = preR + (tr - preR) * (1 + emph);
            sl = std::tanh(sl * g) * makeup; sr2 = std::tanh(sr2 * g) * makeup;
            deL += (sl - deL) * emphC; deR += (sr2 - deR) * emphC;
            float yl = deL + (sl - deL) / (1 + emph), yr = deR + (sr2 - deR) / (1 + emph);
            // hiss is on the tape too: it gets darker and stops with it
            float moving = recording ? 1.0f : float(std::min(av, 1.0));
            if (hissAmp > 0 && moving > 0) { yl += noise() * hissAmp * moving; yr += noise() * hissAmp * moving; }
            // the playback head: its bump, the lows under it, the highs it can't read
            yl = cutL.run(bumpL.run(yl)); yr = cutR.run(bumpR.run(yr));
            yl = hfL.run(yl); yr = hfR.run(yr);
            pole0 += (yl - pole0) * poleC; pole1 += (yr - pole1) * poleC;
            yl = pole0; yr = pole1;
            // age: dropouts and a wandering level
            if (age > 0) {
                if (dropLen <= 0) {
                    if (double(noise() * 0.5f + 0.5f) < dropRate * av) {
                        dropLen = (0.015 + 0.105 * double(noise() * 0.5f + 0.5f)) * sr / std::max(av, 0.1);
                        dropT = 0;
                        dropDepth = 0.4f + 0.6f * (noise() * 0.5f + 0.5f);
                    }
                } else {
                    float s = float(std::sin(pi * dropT / dropLen));
                    float gd = 1 - dropDepth * s * s;
                    yl *= gd; yr *= gd;
                    dropT += 1;
                    if (dropT >= dropLen) dropLen = 0;
                }
                float lv = float(1 - age * 0.4 * (0.5 + 0.5 * std::sin(ph4 * 0.77 + 1.3)));
                yl *= lv; yr *= lv;
            }
            // a lo-fi tape is narrower; the electronics block DC
            float mid = (yl + yr) * 0.5f, side = (yl - yr) * 0.5f * width;
            yl = dcL.run(mid + side); yr = dcR.run(mid - side);
            float ol = yl * level, orr = yr * level;
            pk = std::max({ pk, std::abs(ol), std::abs(orr) });
            oL[i] = xl * dry + ol;
            oR[i] = xr * dry + orr;
        }
        if (recording) ++version;
        peak = std::max(pk, peak * 0.8f);
        readouts[TapeLayout::posSlot] = float(pos / sr);
        readouts[TapeLayout::lengthSlot] = float(double(span) / sr);
        readouts[TapeLayout::loopSlot] = loopMode ? 1.0f : 0.0f;
        readouts[TapeLayout::beatsSlot] = loopMode ? float(beats) : 0.0f;
        readouts[TapeLayout::speedSlot] = float(v);
        readouts[TapeLayout::stateSlot] = recording ? 2.0f : (playing ? 1.0f : 0.0f);
        readouts[TapeLayout::levelSlot] = peak;
        readouts[TapeLayout::capacitySlot] = float(TapeLayout::seconds);
    }

    // SampleBufferNode
    const float* waveBuffer() const override { return bufL.get(); }
    const float* waveBufferR() const override { return bufR.get(); }
    int waveLength() const override { return length; }
    int contentVersion() const override { return version; }
    bool waveRecording() const override { return recording; }
    int bufferCapacity() const override { return cap; }
    StereoAudio snapshot() const override {
        if (length <= 0) return {};
        return StereoAudio(std::vector<float>(bufL.get(), bufL.get() + length), std::vector<float>(bufR.get(), bufR.get() + length));
    }
    void load(const StereoAudio& a) override {
        guard.whileBusy([&] {
            int n = std::min(a.count(), cap);
            a.copyInto(bufL.get(), bufR.get(), n);
            length = n; pos = 0; recording = false; playing = false; motorV = 0; v = 0;
            ++version;
        });
    }

private:
    const TapeSinc& sinc;
    int cap = 0;
    std::unique_ptr<float[]> bufL, bufR;
    LoadGuard guard;
    int version = 0, length = 0;
    double pos = 0, motorV = 0, v = 0;
    bool playing = false, recording = false, playGate = false, recGate = false;
    float heldL = 0, heldR = 0, recPrev0 = 0, recPrev1 = 0, lp0 = 0, lp1 = 0, lp2 = 0, lp3 = 0;
    double ph0 = 0, ph1 = 0.31, ph2 = 0, ph3 = 0.57, ph4 = 0, wowN1 = 0, wowN2 = 0, flN = 0;
    uint32_t rng = 0x9E3779B9u;
    float preL = 0, preR = 0, deL = 0, deR = 0, pole0 = 0, pole1 = 0;
    TapeBiquad bumpL, bumpR, cutL, cutR, hfL, hfR, dcL, dcR;
    double dropT = 0, dropLen = 0; float dropDepth = 0;
    int lastSerial = 0, sinceScrub = 0;
    double scrubTarget = 0;
    float peak = 0;
};

} // namespace

bool tapeSeek(DSPNode* n, double seconds) {
    if (auto* t = dynamic_cast<TapeNode*>(n)) { t->seekRequest = seconds; return true; }
    return false;
}

void tapeHand(DSPNode* n, int mode, double speed) {
    if (auto* t = dynamic_cast<TapeNode*>(n)) {
        if (mode == 2) { t->scrubSpeed = speed; t->scrubSerial++; }
        t->handMode = mode;
    }
}

Factory factoryTape(const std::string& k) {
    if (k == "tape") return make<TapeNode>();
    return nullptr;
}

} // namespace pn
