import Foundation

// MARK: - five plaits: five voices sharing one of 16 macro-oscillator engines (in the spirit of Plaits: harmonics,
// timbre and morph on every engine, a low-pass gate after it), with five braids' scale, glide, chords and box

public enum FivePlaitsLayout {
    public static let algos = ["va", "waveshape", "fm", "formant", "harmonic", "wavetable", "chords", "speech",
                               "swarm", "noise", "particle", "string", "modal", "kick", "snare", "hihat"]
    /// what each voice has, in five braids' slots (level 4, pan 5, attack 6, decay 7 and env 8 sit where they do there)
    public static let voiceParams = ["freq", "fine", "timbre", "morph", "level", "pan", "attack", "decay",
                                     "env → timbre", "harmonics", "lpg colour"]
    /// engines that strike themselves on a trigger and ring out (string, modal, the drums): no low-pass gate
    public static let struck = 11

    static func params() -> [ParamSpec] {
        typealias B = FiveBraidsLayout
        var p: [ParamSpec] = [.choice("algo", "engine", algos, def: 0),
                              .choice("faders", "faders control", voiceParams, def: 0),
                              .choice("sel", "voice", (1...B.voices).map { "voice \($0)" }, def: 0),
                              ParamSpec("master", "master", 0, 1, 0.7, unit: "%"),
                              .choice("root", "root", B.notes, def: 0),
                              .choice("scale", "scale", B.scaleNames, def: 10),
                              ParamSpec("glide", "glide", 0, 3000, 0, unit: "ms", curve: .cubic),
                              .choice("chord", "chord", ["off"] + B.chords.map(\.name), def: 0),
                              .choice("croot", "chord root", B.notes, def: 0),
                              .integer("coct", "chord octave", -2, 2, 0)]
        for v in 0..<B.voices {
            let n = "\(v + 1)"
            p.append(ParamSpec("f\(n)", "\(n) freq", -24, 24, B.defaultFreq[v], unit: "st"))
            p.append(ParamSpec("n\(n)", "\(n) fine", -24, 24, 0, unit: "st"))
            p.append(ParamSpec("t\(n)", "\(n) timbre", 0, 1, 0.5, unit: "%"))
            p.append(ParamSpec("m\(n)", "\(n) morph", 0, 1, 0.5, unit: "%"))
            p.append(ParamSpec("l\(n)", "\(n) level", 0, 1, 0.8, unit: "%"))
            p.append(ParamSpec("p\(n)", "\(n) pan", -1, 1, B.defaultPan[v]))
            p.append(ParamSpec("a\(n)", "\(n) attack", 0, 3000, 0, unit: "ms", curve: .cubic))
            p.append(ParamSpec("d\(n)", "\(n) decay (max = drone)", 0, 5000, 5000, unit: "ms", curve: .cubic))
            p.append(ParamSpec("e\(n)", "\(n) env → timbre", -1, 1, 0, unit: "%"))
            p.append(ParamSpec("h\(n)", "\(n) harmonics", 0, 1, 0.5, unit: "%"))
            p.append(ParamSpec("c\(n)", "\(n) lpg colour", 0, 1, 0.5, unit: "%"))
        }
        for v in 0..<B.voices { p.append(.trigger("g\(v + 1)", "\(v + 1)")) }
        for v in 0..<B.voices { p.append(.toggle("o\(v + 1)", "\(v + 1) on", true)) }
        p.append(.toggle("all", "edit all voices", false))
        p.append(.integer("oct", "octave", -3, 3, 0))
        return p
    }
}

/// A state-variable filter whose coefficients are set apart from running it (set once, run many times).
struct PlaitsSVF {
    var k: Float = 1, a1: Float = 0, a2: Float = 0, a3: Float = 0
    var ic1: Float = 0, ic2: Float = 0, lp: Float = 0, bp: Float = 0
    @inline(__always) mutating func set(_ fc0: Float, _ q: Float, _ sr: Float) {
        let fc = min(max(fc0, 1), sr * 0.45)
        let g = tanf(.pi * fc / sr)
        k = 1 / q; a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    }
    @inline(__always) mutating func run(_ x: Float) {
        let v3 = x - ic2, v1 = a1 * ic1 + a2 * v3, v2 = ic2 + a2 * ic1 + a3 * v3
        ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
        lp = v2; bp = v1
    }
    @inline(__always) func hp(_ x: Float) -> Float { x - k * bp - lp }
}

final class FivePlaitsNode: DSPNode {
    // the same inlets, outlets and readouts as five braids:
    // inputs 0 pitch, 1 trig, 2–6 each voice's own pitch; readouts 0–4 notes, 5–9 loudness, 10–14 trigger counts,
    // 15–19 what each voice's own pitch inlet adds
    private static let vowels: [[Float]] = [[730, 1090, 2440], [530, 1840, 2480], [270, 2290, 3010], [570, 840, 2410], [300, 870, 2240]]
    private static let ratios: [Float] = [0.5, 1, 1.5, 2, 3, 4, 5, 7]
    private static let chords: [[Float]] = [[0, 12, 19, 24], [0, 7, 12, 19], [0, 5, 7, 12], [0, 3, 7, 10], [0, 3, 7, 14],
                                           [0, 3, 10, 14], [0, 3, 10, 17], [0, 4, 9, 14], [0, 4, 11, 14], [0, 4, 7, 11], [0, 4, 7, 12]]
    private static let metal: [Float] = [1, 1.342, 1.2312, 1.6532, 1.9523, 2.1523]
    private static let bar: [Float] = [1, 2.756, 5.404, 8.933]

    private final class Voice {
        var p: Float = 0, p2: Float = 0
        var ph = [Float](repeating: 0, count: 8)
        var f1 = PlaitsSVF(), f2 = PlaitsSVF(), f3 = PlaitsSVF(), lpg = PlaitsSVF()
        var modes = [PlaitsSVF](repeating: PlaitsSVF(), count: 4)
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        var w = 0
        var fb: Float = 0, hp: Float = 0, pf: Float = 1, pe: Float = 0, amp: Float = 0, exc: Float = 0
        var env: Float = 1, stage = 3, cnt = 0
        var lastHz: Float = 0, lh: Float = log2f(110), hz: Float = 110
        var t: Float = 0.5, m: Float = 0.5, h: Float = 0.5
        var pluck = false
        var trigEdge = EdgeDetector()
        var count = 0
        var on: Float = 1, onTarget: Float = 1
        var targetHz: Float = 110, timbre: Float = 0.5, morph: Float = 0.5, harm: Float = 0.5, colour: Float = 0.5, level: Float = 0.8
        var gl: Float = 0.7, gr: Float = 0.7, attack: Float = 0.001, decay: Float = 1, drone = true, envAmt: Float = 0
        var rng: UInt32
        init(seed: UInt32) {
            rng = seed
            buf.initialize(repeating: 0, count: 8192)
            for k in 0..<8 { ph[k] = Float(k) / 8 }
        }
        deinit { buf.deallocate() }
        @inline(__always) func rand() -> Float {
            rng = rng &* 1664525 &+ 1013904223
            return Float(rng >> 8) / Float(1 << 24) * 2 - 1
        }
        func trig() { stage = 1; pluck = true; count &+= 1 }
    }

    private let v: [Voice]
    private var algo = 0
    private var m: Float = 0.7
    private var gk: Float = 0.003
    private let kPitch: Float      // the kick's pitch sweep, per sample

    override init(spec: ModuleSpec, sampleRate: Double) {
        v = (0..<FiveBraidsLayout.voices).map { Voice(seed: UInt32(54321 + $0 * 7919)) }
        kPitch = expf(-1 / (0.012 * Float(sampleRate)))
        super.init(spec: spec, sampleRate: sampleRate)
    }

    @inline(__always) private static func blep(_ t0: Float, _ dt: Float) -> Float {
        if t0 < dt { let t = t0 / dt; return t + t - t * t - 1 }
        if t0 > 1 - dt { let t = (t0 - 1) / dt; return t * t + t + t + 1 }
        return 0
    }
    @inline(__always) private static func saw(_ p: Float, _ dt: Float) -> Float { 2 * p - 1 - blep(p, dt) }
    @inline(__always) private static func sqr(_ p: Float, _ dt: Float, _ pw: Float) -> Float {
        (p < pw ? 1 : -1) + blep(p, dt) - blep((p - pw + 1).truncatingRemainder(dividingBy: 1), dt)
    }
    @inline(__always) private static func tri(_ p: Float) -> Float { p < 0.5 ? 4 * p - 1 : 3 - 4 * p }
    /// the wavetable's eight waves: sine, triangle, saw, square, narrow pulse, folded sine, sine cubed, half sine
    @inline(__always) private static func table(_ k: Int, _ p: Float, _ dt: Float) -> Float {
        let tau = 2 * Float.pi
        switch k {
        case 0: return sinf(tau * p)
        case 1: return tri(p)
        case 2: return saw(p, dt)
        case 3: return sqr(p, dt, 0.5)
        case 4: return sqr(p, dt, 0.2)
        case 5: return sinf(sinf(tau * p) * 2.5)
        case 6: let s = sinf(tau * p); return s * s * s
        default: return max(sinf(tau * p), 0) * 2 - 0.64
        }
    }
    /// the time a struck engine rings for, from its morph
    @inline(__always) private func ring(_ morph: Float, _ shortest: Float, _ longest: Float) -> Float {
        expf(-5 / ((shortest + morph * morph * longest) * Float(sampleRate)))
    }

    private func pluckFill(_ s: Voice) {
        let sr = Float(sampleRate)
        let L = Int(min(8190, sr / s.hz))
        var lp: Float = 0
        let a = 0.05 + s.t * 0.95
        for i in 0..<(L + 2) {
            lp += a * (s.rand() - lp)
            s.buf[(s.w - i + 8192) & 8191] = lp
        }
    }

    @inline(__always) private func envelope(_ s: Voice) -> Float {
        let sr = Float(sampleRate)
        if s.stage == 1 {
            s.env += 1 / (s.attack * sr)
            if s.env >= 1 { s.env = 1; s.stage = s.drone ? 3 : 2 }
        } else if s.stage == 2 {
            s.env *= expf(-5 / (s.decay * sr))
            if s.env < 1e-4 { s.env = 0; s.stage = 0 }
        } else if s.stage == 3 && !s.drone {
            s.stage = 2
        }
        return s.env
    }

    @inline(__always) private func tick(_ s: Voice) -> Float {
        let sr = Float(sampleRate), tau = 2 * Float.pi
        s.lh += (log2f(s.targetHz) - s.lh) * gk
        s.hz = exp2f(s.lh)
        let e = envelope(s)
        s.t += (min(1, max(0, s.timbre + s.envAmt * e)) - s.t) * 0.002
        s.m += (s.morph - s.m) * 0.002
        s.h += (s.harm - s.h) * 0.002
        let t = s.t, mo = s.m, h = s.h, f = s.hz, dt = min(f / sr, 0.49), p = s.p
        let strike = s.pluck
        var o: Float = 0
        switch algo {
        case 0:   // va: a pulse (timbre narrows it) and a saw → triangle (morph), detuned by harmonics
            let r = exp2f((h * 2 - 1) * 12 / 12), d2 = min(dt * r, 0.49)
            s.p2 = (s.p2 + d2).truncatingRemainder(dividingBy: 1)
            let o2 = Self.saw(s.p2, d2) * (1 - mo) + Self.tri(s.p2) * mo
            o = (Self.sqr(p, dt, 0.5 - t * 0.45) + o2) * 0.5
        case 1:   // waveshape: a triangle bent by morph, folded (timbre), folder → clipper (harmonics)
            let x = Self.tri(p) + (mo - 0.5) * 0.8, drive = 1 + t * 8
            o = sinf(x * drive * .pi / 2) * (1 - h) + tanhf(x * drive) * h
        case 2:   // fm: two operators, harmonics the ratio, timbre the index, morph the modulator's feedback
            let r = Self.ratios[min(7, Int(h * 8))]
            s.p2 = (s.p2 + dt * r).truncatingRemainder(dividingBy: 1)
            let mm = sinf(tau * s.p2 + mo * 1.5 * s.fb); s.fb = mm
            o = sinf(tau * p + t * 6 * mm)
        case 3:   // formant: two formants on every cycle, timbre where, harmonics how far apart, morph how narrow
            let F1 = 200 + t * 2000, F2 = F1 * (1 + h * 3), env = powf(1 - p, 1 + mo * 6)
            o = (sinf(tau * p * F1 / f) + 0.6 * sinf(tau * p * F2 / f)) * env * 1.6
        case 4:   // harmonic: a bump of partials, timbre where, morph how wide, harmonics fades the even ones
            let k0 = 1 + t * 15, wd = 0.5 + mo * 6
            var sum: Float = 0, wt: Float = 0, k = 1
            while k <= 16 && Float(k) * dt < 0.45 {
                var a = expf(-(Float(k) - k0) * (Float(k) - k0) / (2 * wd * wd))
                if k % 2 == 0 { a *= 1 - h }
                sum += a * sinf(tau * Float(k) * p); wt += a; k += 1
            }
            o = wt > 0 ? sum / sqrtf(wt) : 0
        case 5:   // wavetable: timbre scans 8 waves, morph bends the phase, harmonics opens a low-pass
            let warp = exp2f((mo - 0.5) * 3), q = powf(p, warp)
            let pos = t * 7, a = Int(min(pos, 6.999)), fr = pos - Float(a)
            let x = Self.table(a, q, dt) * (1 - fr) + Self.table(a + 1, q, dt) * fr
            s.f1.set(f * (1 + h * h * 40), 0.7, sr); s.f1.run(x); o = s.f1.lp
        case 6:   // chords: four saws → squares (morph), harmonics the chord, timbre the inversion
            let iv = Self.chords[min(10, Int(h * 11))], inv = Int(t * 4.999)
            for k in 0..<4 {
                let st = iv[k] + (k < inv ? 12 : 0), d = min(dt * exp2f(st / 12), 0.49)
                s.ph[k] = (s.ph[k] + d).truncatingRemainder(dividingBy: 1)
                o += Self.saw(s.ph[k], d) * (1 - mo) + Self.sqr(s.ph[k], d, 0.5) * mo
            }
            o *= 1.0
        case 7:   // speech: three formants, timbre the vowel, morph shifts them, harmonics breathes noise in
            let x = Self.saw(p, dt) * (1 - h * h) + s.rand() * h * h, vv = t * 4, a = min(3, Int(vv)), fr = vv - Float(a)
            let sh = 0.7 + mo * 0.8, A = Self.vowels[a], B = Self.vowels[a + 1]
            s.f1.set((A[0] * (1 - fr) + B[0] * fr) * sh, 8, sr); s.f1.run(x)
            s.f2.set((A[1] * (1 - fr) + B[1] * fr) * sh, 10, sr); s.f2.run(x)
            s.f3.set((A[2] * (1 - fr) + B[2] * fr) * sh, 12, sr); s.f3.run(x)
            o = (s.f1.bp + s.f2.bp * 0.6 + s.f3.bp * 0.4) * 0.45
        case 8:   // swarm: eight saws, timbre spreads them, harmonics lifts the upper four, morph thins the low end
            for k in 0..<8 {
                let d = min(dt * (1 + Float(k) * 0.143 * t * 0.2 - t * 0.1) * (k >= 4 ? 1 + h : 1), 0.49)
                s.ph[k] = (s.ph[k] + d).truncatingRemainder(dividingBy: 1)
                o += Self.saw(s.ph[k], d)
            }
            o /= 1.75
            let a = expf(-tau * (20 + mo * mo * 3000) / sr)
            s.hp = a * s.hp + (1 - a) * o; o -= s.hp
        case 9:   // noise: timbre the cutoff (from the pitch), morph the resonance, harmonics low → band → high pass
            let n = s.rand(), q = 0.6 + mo * 15
            s.f1.set(f * (0.25 + t * 8), q, sr); s.f1.run(n)
            let hp = s.f1.hp(n)
            o = (h < 0.5 ? s.f1.lp + (s.f1.bp - s.f1.lp) * h * 2 : s.f1.bp + (hp - s.f1.bp) * (h - 0.5) * 2) * 0.8
        case 10:  // particle: dust (timbre how much) ringing a resonator, morph how long, harmonics how wild the pitch
            s.cnt += 1
            if s.rand() > 1 - t * t * 0.02 {
                s.exc = s.rand()
                s.pf = exp2f(s.rand() * h * 2)
                s.f1.set(f * s.pf, 4 + mo * mo * 200, sr)
            } else if s.cnt == 1 {
                s.f1.set(f * s.pf, 4 + mo * mo * 200, sr)
            }
            s.f1.run(s.exc); s.exc = 0
            o = s.f1.bp * 10
        case 11:  // string: plucked (timbre how bright), morph how long, harmonics how dark it turns
            if strike || abs(s.lastHz - s.targetHz) > 0.5 {
                let first = s.lastHz == 0
                s.lastHz = s.targetHz; s.hz = s.targetHz; s.lh = log2f(s.hz)
                if strike || first || s.amp > 0.01 { pluckFill(s); s.amp = 1 }
            }
            let L = min(8190, sr / s.hz)
            let r = (Float(s.w) - L + 8192).truncatingRemainder(dividingBy: 8192), i = Int(r), fr = r - Float(i)
            let a = s.buf[i & 8191] * (1 - fr) + s.buf[(i + 1) & 8191] * fr
            let b = s.buf[(i + 1) & 8191] * (1 - fr) + s.buf[(i + 2) & 8191] * fr
            let lw = 0.5 - h * 0.4, loss = 0.98 + mo * 0.0199
            o = (a * (1 - lw) + b * lw) * loss
            s.buf[s.w] = o; s.w = (s.w + 1) & 8191
            s.amp *= ring(mo, 0.2, 6)
            o *= 3
        case 12:  // modal: four struck modes, harmonics harmonic → bar-like, timbre the strike's brightness, morph the ring
            if s.cnt % 32 == 0 {
                for k in 0..<4 {
                    let ratio = Float(k + 1) * (1 - h) + Self.bar[k] * h
                    s.modes[k].set(f * ratio, 20 + mo * mo * 800, sr)
                }
            }
            s.cnt += 1
            if strike || s.lastHz == 0 { s.exc = 1; s.amp = 1; s.lastHz = s.targetHz }
            let x = s.exc * (s.rand() * t + (1 - t)); s.exc *= 0.6 + t * 0.35
            for k in 0..<4 { s.modes[k].run(x); o += s.modes[k].bp / Float(k + 1) }
            o *= 10
            s.amp *= ring(mo, 0.1, 4)
        case 13:  // kick: a sine falling from a punch (harmonics), driven (timbre), morph the decay
            if strike { s.amp = 1; s.pe = 1; s.p = 0 }
            s.pe *= kPitch
            let d = min(dt * (1 + s.pe * h * 8), 0.49)
            let drive = 1 + t * 6
            o = tanhf(sinf(tau * s.p) * drive) / tanhf(drive) * s.amp
            s.p = (s.p + d).truncatingRemainder(dividingBy: 1)
            s.amp *= ring(mo, 0.05, 2)
        case 14:  // snare: two body modes and noise, harmonics the balance, timbre the noise's colour, morph the decay
            if strike { s.amp = 1; s.pe = 1; s.p = 0; s.p2 = 0; s.f1.set(1500 + t * 6000, 0.8, sr) }
            s.pe *= kPitch
            let d1 = min(dt * (1 + s.pe), 0.49), d2 = min(dt * 1.47 * (1 + s.pe), 0.49)
            let body = sinf(tau * s.p) + 0.6 * sinf(tau * s.p2)
            let n = s.rand(); s.f1.run(n)
            o = (body * (1 - h) + s.f1.bp * 2.5 * h) * 2 * s.amp
            s.p = (s.p + d1).truncatingRemainder(dividingBy: 1); s.p2 = (s.p2 + d2).truncatingRemainder(dividingBy: 1)
            s.amp *= ring(mo, 0.04, 1)
        case 15:  // hihat: six square waves and noise (harmonics), through a high-pass (timbre), morph the decay
            if strike { s.amp = 1; s.f1.set(f * (4 + t * 40), 0.7, sr) }
            var mtl: Float = 0
            for k in 0..<6 {
                s.ph[k] = (s.ph[k] + min(dt * Self.metal[k] * 3, 0.49)).truncatingRemainder(dividingBy: 1)
                mtl += s.ph[k] < 0.5 ? 1 : -1
            }
            let x = mtl / 6 * (1 - h) + s.rand() * h
            s.f1.run(x)
            o = s.f1.hp(x) * 4.5 * s.amp
            s.amp *= ring(mo, 0.01, 0.6)
        default: break
        }
        s.pluck = false
        s.p = algo == 13 || algo == 14 ? s.p : (p + dt).truncatingRemainder(dividingBy: 1)
        var vca: Float = 1
        if algo < FivePlaitsLayout.struck {
            // the low-pass gate: colour 0 a plain VCA, 1 a filter that closes with it
            let c = s.colour
            s.lpg.set(30 * powf(600, e), 0.7, sr); s.lpg.run(o)
            o += (s.lpg.lp - o) * c
            vca = e
        }
        s.on += (s.onTarget - s.on) * 0.003
        return o * vca * s.level * s.level * s.on
    }

    override func process(frames: Int, inputs: UnsafePointer<UnsafePointer<Float>>, connected: UInt64, ctx: ProcessContext) {
        let L = FiveBraidsLayout.self
        let newAlgo = clampIndex(params[0], FivePlaitsLayout.algos.count)
        if newAlgo != algo {
            algo = newAlgo
            for s in v { s.buf.update(repeating: 0, count: 8192); s.lastHz = 0; s.amp = 0; s.exc = 0 }
        }
        let master = params[3], root = clampIndex(params[4], 12), scale = clampIndex(params[5], L.scaleNames.count)
        let glide = params[6] * 0.001
        gk = glide < 0.002 ? 0.003 : 1 - expf(-1 / (glide * Float(sampleRate)))
        let chord = clampIndex(params[7], L.chords.count + 1), croot = clampIndex(params[8], 12)
        let coct = Int(params[9].rounded())
        let octave = L.octIndex < paramCount ? 12 * params[L.octIndex].rounded() : 0
        let hasPitch = isConnected(connected, 0), hasTrig = isConnected(connected, 1)
        let np = hasPitch ? inVoices[0] : 1
        for (k, s) in v.enumerated() {
            let b = L.base(k)
            var note: Float
            if hasPitch && np > 1 {
                note = 60 + cvSemitones(voice(inputs[0], k % np)[frames - 1])
            } else {
                note = L.note(k, freq: params[b], root: root, scale: scale, chord: chord, croot: croot, coct: coct,
                              cv: hasPitch ? cvSemitones(inputs[0][frames - 1]) : 0)
            }
            note += octave
            let own = isConnected(connected, 2 + k) ? cvSemitones(inputs[2 + k][frames - 1]) : 0
            note += own
            readouts[15 + k] = own
            // a chord plays its own notes: fine tune (free, off the scale) would pull a voice off it
            if chord == 0 || np > 1 { note += params[b + 1] }
            readouts[k] = note
            s.targetHz = 440 * exp2f((note - 69) / 12)
            s.timbre = params[b + 2]; s.morph = params[b + 3]; s.level = params[b + 4]
            let a = (params[b + 5] + 1) * 0.5 * .pi / 2
            s.gl = cosf(a); s.gr = sinf(a)
            s.attack = max(params[b + 6], 1) * 0.001
            s.drone = params[b + 7] >= 4990
            s.decay = max(params[b + 7], 10) * 0.001
            s.envAmt = params[b + 8]
            s.harm = params[b + 9]
            s.colour = params[b + 10]
            if consumeTrigger(L.trigIndex(k)) { s.trig() }
            s.onTarget = params[L.onIndex(k)] > 0.5 ? 1 : 0
        }
        let oL = outputs[0], oR = outputs[1]
        let trigIn = inputs[1]
        let own = patchedOutputs >> 2
        for i in 0..<frames {
            if hasTrig && v[0].trigEdge.rising(trigIn[i]) { for s in v { s.trig() } }
            m += (master - m) * 0.001
            var l: Float = 0, r: Float = 0
            let g = m * m * 0.45
            for (k, s) in v.enumerated() {
                let o = tick(s)
                if own & (1 << UInt64(k)) != 0 { outputs[2 + k][i] = tanhf(o * g * 1.4); continue }
                l += o * s.gl; r += o * s.gr
            }
            oL[i] = tanhf(l * g); oR[i] = tanhf(r * g)
        }
        for (k, s) in v.enumerated() {
            readouts[5 + k] = (algo >= FivePlaitsLayout.struck ? min(s.amp, 1) : s.env) * s.level * s.onTarget
            readouts[10 + k] = Float(s.count % 1_000_000)
        }
    }
}
