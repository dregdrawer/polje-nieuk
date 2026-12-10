import Foundation

// MARK: - five braids: five macro-oscillator voices sharing one of 19 algorithms, a scale, glide and chords

public enum FiveBraidsLayout {
    public static let voices = 5
    /// the boxes built this way: five braids and five plaits share the layout, the view and the voice switches
    public static let kinds: Set<String> = ["fivebraids", "fiveplaits"]
    public static let algos = ["csaw", "morph", "saw/sqr", "fold", "buzz", "sqr sub", "saw sub", "swarm", "comb",
                               "fm", "fb fm", "chaos fm", "pluck", "vosim", "vowel", "harmo", "noise", "twin pk", "toy"]
    /// what each voice has (the faders show one of these for all five at once)
    public static let voiceParams = ["freq", "fine", "timbre", "colour", "level", "pan", "attack", "decay",
                                     "env → timbre", "bits", "rate"]
    public static let perVoice = 11
    /// 0 algorithm, 1 what the faders control, 2 selected voice, 3 master, 4 root, 5 scale, 6 glide,
    /// 7 chord, 8 chord root, 9 chord octave
    public static let globals = 10
    public static func base(_ v: Int) -> Int { globals + v * perVoice }
    /// the five trigger buttons, after the voices
    public static func trigIndex(_ v: Int) -> Int { globals + voices * perVoice + v }
    /// each voice on / off (the 1–5 buttons), stored after the triggers so older patches keep their slots
    public static func onIndex(_ v: Int) -> Int { globals + voices * perVoice + voices + v }
    /// the switch under the keyboard: a change to one voice's setting moves the same setting of every voice
    public static let allIndex = globals + voices * perVoice + 2 * voices
    /// every voice up or down whole octaves (stored last, so older patches keep their slots; shown with the shared rows)
    public static let octIndex = allIndex + 1
    /// the voice and the setting a parameter belongs to (nil for the shared ones)
    public static func voiceSetting(_ i: Int) -> (voice: Int, setting: Int)? {
        i >= globals && i < globals + voices * perVoice ? ((i - globals) / perVoice, (i - globals) % perVoice) : nil
    }
    /// the inlets: pitch, trig, then one pitch inlet per voice
    public static let inputs = ["pitch", "trig"] + (1...voices).map { "\($0)" }
    /// the outlets: the stereo mix, then each voice on its own (patched: that voice leaves the mix)
    public static let outputs = ["L", "R"] + (1...voices).map { "\($0)" }
    public static let notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    public static let scaleNames = ["off (free)", "chromatic", "major", "minor", "dorian", "phrygian", "lydian",
                                    "mixolydian", "harm. minor", "major pent.", "minor pent.", "blues", "whole tone",
                                    "octaves", "fifths"]
    static let scales: [[Int]] = [[], [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11], [0, 2, 4, 5, 7, 9, 11], [0, 2, 3, 5, 7, 8, 10],
                                  [0, 2, 3, 5, 7, 9, 10], [0, 1, 3, 5, 7, 8, 10], [0, 2, 4, 6, 7, 9, 11], [0, 2, 4, 5, 7, 9, 10],
                                  [0, 2, 3, 5, 7, 8, 11], [0, 2, 4, 7, 9], [0, 3, 5, 7, 10], [0, 3, 5, 6, 7, 10],
                                  [0, 2, 4, 6, 8, 10], [0], [0, 7]]
    public static let chords: [(name: String, iv: [Int])] = [
        ("maj", [4, 7]), ("min", [3, 7]), ("5", [7]), ("sus2", [2, 7]), ("sus4", [5, 7]), ("aug", [4, 8]), ("dim", [3, 6]),
        ("6", [4, 7, 9]), ("m6", [3, 7, 9]), ("7", [4, 7, 10]), ("maj7", [4, 7, 11]), ("m7", [3, 7, 10]), ("mMaj7", [3, 7, 11]),
        ("m7♭5", [3, 6, 10]), ("dim7", [3, 6, 9]), ("7sus4", [5, 7, 10]), ("add9", [4, 7, 14]), ("madd9", [3, 7, 14]),
        ("6/9", [4, 7, 9, 14]), ("9", [4, 7, 10, 14]), ("maj9", [4, 7, 11, 14]), ("m9", [3, 7, 10, 14]),
        ("7♭9", [4, 7, 10, 13]), ("7♯9", [4, 7, 10, 15]), ("11", [7, 10, 14, 17]), ("m11", [3, 10, 14, 17]),
        ("13", [4, 10, 14, 21]), ("maj7♯11", [4, 7, 11, 18]), ("quartal", [5, 10, 15, 20]), ("so what", [5, 10, 15, 19]),
        ("cluster", [1, 2, 3, 4]), ("octaves", [12, 19, 24, 31])]
    /// a chord's five notes from its root: the bass an octave down, then four chord tones (doubled an octave
    /// up when the chord has fewer)
    public static func chordOffsets(_ c: Int) -> [Int] {
        let iv = chords[min(max(c, 0), chords.count - 1)].iv
        var tones = iv
        let all = [0] + iv
        var k = 0
        while tones.count < 4 { tones.append(all[k % all.count] + 12 * (1 + k / all.count)); k += 1 }
        tones.sort()
        return [-12] + Array(tones.prefix(4))
    }
    static let defaultFreq: [Float] = [0, 3, 7, 12, 15]
    static let defaultPan: [Float] = [-0.6, -0.3, 0, 0.3, 0.6]

    static func params() -> [ParamSpec] {
        var p: [ParamSpec] = [.choice("algo", "algorithm", algos, def: 0),
                              .choice("faders", "faders control", voiceParams, def: 0),
                              .choice("sel", "voice", (1...voices).map { "voice \($0)" }, def: 0),
                              ParamSpec("master", "master", 0, 1, 0.7, unit: "%"),
                              .choice("root", "root", notes, def: 0),
                              .choice("scale", "scale", scaleNames, def: 10),
                              ParamSpec("glide", "glide", 0, 3000, 0, unit: "ms", curve: .cubic),
                              .choice("chord", "chord", ["off"] + chords.map(\.name), def: 0),
                              .choice("croot", "chord root", notes, def: 0),
                              .integer("coct", "chord octave", -2, 2, 0)]
        for v in 0..<voices {
            let n = "\(v + 1)"
            p.append(ParamSpec("f\(n)", "\(n) freq", -24, 24, defaultFreq[v], unit: "st"))
            p.append(ParamSpec("n\(n)", "\(n) fine", -24, 24, 0, unit: "st"))
            p.append(ParamSpec("t\(n)", "\(n) timbre", 0, 1, 0.5, unit: "%"))
            p.append(ParamSpec("c\(n)", "\(n) colour", 0, 1, 0.5, unit: "%"))
            p.append(ParamSpec("l\(n)", "\(n) level", 0, 1, 0.8, unit: "%"))
            p.append(ParamSpec("p\(n)", "\(n) pan", -1, 1, defaultPan[v]))
            p.append(ParamSpec("a\(n)", "\(n) attack", 0, 3000, 0, unit: "ms", curve: .cubic))
            p.append(ParamSpec("d\(n)", "\(n) decay (max = drone)", 0, 5000, 5000, unit: "ms", curve: .cubic))
            p.append(ParamSpec("e\(n)", "\(n) env → timbre", -1, 1, 0, unit: "%"))
            p.append(ParamSpec("b\(n)", "\(n) bits (16 = off)", 1, 16, 16, unit: "bit"))
            p.append(.integer("r\(n)", "\(n) rate ÷", 1, 32, 1))
        }
        for v in 0..<voices { p.append(.trigger("g\(v + 1)", "\(v + 1)")) }
        for v in 0..<voices { p.append(.toggle("o\(v + 1)", "\(v + 1) on", true)) }
        p.append(.toggle("all", "edit all voices", false))
        p.append(.integer("oct", "octave", -3, 3, 0))
        return p
    }

    /// The MIDI note voice v plays (before its fine tune), from the knobs alone — for the display.
    public static func note(_ v: Int, freq: Float, root: Int, scale: Int, chord: Int, croot: Int, coct: Int, cv: Float = 0) -> Float {
        if chord > 0 {
            return Float(48 + croot + 12 * coct + chordOffsets(chord - 1)[v]) + cv
        }
        var m = 48 + Float(root) + freq + cv
        let sc = scales[min(max(scale, 0), scales.count - 1)]
        if !sc.isEmpty {
            var best = m.rounded(), bd: Float = 99
            for k in Int(m.rounded(.down)) - 12...Int(m.rounded(.up)) + 12 {
                let pc = ((k - root) % 12 + 12) % 12
                if sc.contains(pc) && abs(Float(k) - m) < bd { bd = abs(Float(k) - m); best = Float(k) }
            }
            m = best
        }
        return m
    }
}

final class FiveBraidsNode: DSPNode {
    // inputs: 0 pitch (0.1 = 1 octave: a chord on it gives each voice a note), 1 trig (every voice),
    // 2–6 each voice's own pitch, added to its note (an LFO for vibrato, a sequence for one voice)
    // readouts: 0–4 each voice's note (MIDI), 5–9 its loudness, 10–14 how many times it's been triggered,
    // 15–19 what its own pitch inlet adds (semitones: the freq fader shows it)
    private static let vowels: [[Float]] = [[730, 1090, 2440], [530, 1840, 2480], [270, 2290, 3010], [570, 840, 2410], [300, 870, 2240]]
    private static let ratios: [Float] = [0.5, 1, 1.5, 2, 3, 4, 5, 7]

    private struct SVF {
        var a: Float = 0, b: Float = 0, lp: Float = 0, bp: Float = 0
        @inline(__always) mutating func run(_ x: Float, _ fc0: Float, _ q: Float, _ sr: Float) {
            let fc = min(max(fc0, 1), sr * 0.45)
            let g = tanf(.pi * fc / sr), k = 1 / q, a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
            let v3 = x - b, v1 = a1 * a + a2 * v3, v2 = b + a2 * a + a3 * v3
            a = 2 * v1 - a; b = 2 * v2 - b
            lp = v2; bp = v1
        }
    }

    private final class Voice {
        var p: Float = 0, p2: Float = 0, sub: Float = 0
        var sw = [Float](repeating: 0, count: 7)
        var f1 = SVF(), f2 = SVF(), f3 = SVF()
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: 8192)
        var w = 0
        var fb: Float = 0, x: Float = 0.5, hp: Float = 0
        var env: Float = 1, stage = 3, hold = 0, cnt = 0, held: Float = 0, rh: Float = 0
        var lastHz: Float = 0, lh: Float = log2f(110), hz: Float = 110
        var t: Float = 0.5, c: Float = 0.5
        var pluck = false
        var trigEdge = EdgeDetector()
        var count = 0
        var on: Float = 1, onTarget: Float = 1      // switched off / on: faded over a few ms, no click
        // this block's settings
        var targetHz: Float = 110, timbre: Float = 0.5, colour: Float = 0.5, level: Float = 0.8
        var gl: Float = 0.7, gr: Float = 0.7, attack: Float = 0.001, decay: Float = 1, drone = true
        var envAmt: Float = 0, bits: Float = 16, rate = 1
        var rng: UInt32
        init(seed: UInt32) {
            rng = seed
            buf.initialize(repeating: 0, count: 8192)
            for k in 0..<7 { sw[k] = Float(k) / 7 }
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

    override init(spec: ModuleSpec, sampleRate: Double) {
        v = (0..<FiveBraidsLayout.voices).map { Voice(seed: UInt32(12345 + $0 * 7919)) }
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
    @inline(__always) private static func morphWave(_ k: Int, _ p: Float, _ dt: Float) -> Float {
        switch k { case 0: return tri(p); case 1: return saw(p, dt); case 2: return sqr(p, dt, 0.5); default: return sqr(p, dt, 0.12) }
    }

    private func pluckFill(_ s: Voice) {
        let sr = Float(sampleRate)
        let L = Int(min(8190, sr / s.hz))
        var lp: Float = 0
        let a = 0.05 + s.c * 0.95
        for i in 0..<(L + 2) {
            lp += a * (s.rand() - lp)
            s.buf[(s.w - i + 8192) & 8191] = lp
        }
        s.pluck = false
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
        s.c += (s.colour - s.c) * 0.002
        let t = s.t, c = s.c, f = s.hz, dt = min(f / sr, 0.49), p = s.p
        var o: Float = 0
        switch algo {
        case 0:   // csaw
            o = Self.saw(p, dt)
            if p < t * 0.5 { o = -1 + (c * 2 - 1) * 0.8 }
        case 1:   // morph: triangle → saw → square → thin pulse, through a low-pass
            let mm = t * 3, a = Int(min(mm, 2.999)), fr = mm - Float(a)
            let w0 = Self.morphWave(a, p, dt), w1 = Self.morphWave(a + 1, p, dt)
            s.f1.run(w0 * (1 - fr) + w1 * fr, 40 * powf(500, c), 1.8, sr); o = s.f1.lp
        case 2: o = Self.saw(p, dt) * (1 - c) + Self.sqr(p, dt, 0.5 - t * 0.45) * c
        case 3:   // fold
            let src = sinf(tau * p) * (1 - c) + Self.tri(p) * c
            o = sinf(src * (1 + t * 9) * .pi / 2)
        case 4:   // buzz
            let n = max(1, min(32, Int(1 + t * 31), Int(0.45 / dt)))
            var sum: Float = 0, wt: Float = 0
            for k in 1...n { let a = powf(Float(k), -c * 2); sum += a * cosf(tau * Float(k) * p); wt += a }
            o = sum / wt
        case 5: o = Self.sqr(p, dt, 0.5 - t * 0.45) * 0.7 + c * 0.7 * Self.sqr(s.sub, dt / 2, 0.5)
        case 6: o = Self.saw(p, dt) * 0.7 + c * 0.7 * Self.saw(s.sub, dt / 2)
        case 7:   // swarm
            for k in 0..<7 {
                let d = dt * (1 + Float(k - 3) * t * 0.025)
                s.sw[k] = (s.sw[k] + d).truncatingRemainder(dividingBy: 1)
                o += Self.saw(s.sw[k], d)
            }
            o /= 3
            let a = expf(-tau * (20 + c * c * 3000) / sr)
            s.hp = a * s.hp + (1 - a) * o; o -= s.hp
        case 8:   // comb
            let x = Self.saw(p, dt) * 0.5, D = max(2, (0.05 + t * 0.95) / dt)
            let r = (Float(s.w) - D + 8192).truncatingRemainder(dividingBy: 8192), i = Int(r), fr = r - Float(i)
            let d = s.buf[i & 8191] * (1 - fr) + s.buf[(i + 1) & 8191] * fr
            o = x + (c * 1.9 - 0.95) * d
            s.buf[s.w] = tanhf(o); s.w = (s.w + 1) & 8191
            o *= 1.4
        case 9:   // fm
            let r = Self.ratios[min(7, Int(c * 8))]
            s.p2 = (s.p2 + dt * r).truncatingRemainder(dividingBy: 1)
            o = sinf(tau * p + t * 8 * sinf(tau * s.p2))
        case 10:  // feedback fm
            s.p2 = (s.p2 + dt).truncatingRemainder(dividingBy: 1)
            let mm = sinf(tau * s.p2 + t * 1.6 * s.fb); s.fb = mm
            o = sinf(tau * p + c * 6 * mm)
        case 11:  // chaos fm
            s.cnt += 1
            if s.cnt >= 64 { s.cnt = 0; s.x = (3.5 + t * 0.5) * s.x * (1 - s.x) }
            s.p2 = (s.p2 + dt * (0.5 + s.x * 2)).truncatingRemainder(dividingBy: 1)
            o = sinf(tau * p + c * 8 * sinf(tau * s.p2))
        case 12:  // pluck
            if s.pluck || abs(s.lastHz - s.targetHz) > 0.5 {
                s.lastHz = s.targetHz; s.hz = s.targetHz; s.lh = log2f(s.hz)
                if s.pluck || s.stage != 0 { pluckFill(s) }
            }
            let L = min(8190, 1 / dt)
            let r = (Float(s.w) - L + 8192).truncatingRemainder(dividingBy: 8192), i = Int(r), fr = r - Float(i)
            let a = s.buf[i & 8191] * (1 - fr) + s.buf[(i + 1) & 8191] * fr
            let b = s.buf[(i + 1) & 8191] * (1 - fr) + s.buf[(i + 2) & 8191] * fr
            o = (a + b) * 0.5 * (0.985 + t * 0.0149)
            s.buf[s.w] = o; s.w = (s.w + 1) & 8191
            o *= 1.5
        case 13:  // vosim
            let env = (1 - p) * (1 - p), F1 = 200 + t * 1800, F2 = 500 + c * 3000
            o = (sinf(tau * p * F1 / f) + sinf(tau * p * F2 / f)) * env * 0.6
        case 14:  // vowel
            let x = Self.saw(p, dt), vv = t * 4, a = min(3, Int(vv)), fr = vv - Float(a), sh = 0.7 + c * 0.8
            let A = Self.vowels[a], B = Self.vowels[a + 1]
            s.f1.run(x, (A[0] * (1 - fr) + B[0] * fr) * sh, 8, sr)
            s.f2.run(x, (A[1] * (1 - fr) + B[1] * fr) * sh, 10, sr)
            s.f3.run(x, (A[2] * (1 - fr) + B[2] * fr) * sh, 12, sr)
            o = (s.f1.bp + s.f2.bp * 0.6 + s.f3.bp * 0.4) * 1.6
        case 15:  // harmonics
            let k0 = 1 + t * 15, wd = 0.5 + c * 6
            var sum: Float = 0, wt: Float = 0, k = 1
            while k <= 16 && Float(k) * dt < 0.45 {
                let a = expf(-(Float(k) - k0) * (Float(k) - k0) / (2 * wd * wd))
                sum += a * sinf(tau * Float(k) * p); wt += a; k += 1
            }
            o = wt > 0 ? sum / sqrtf(wt * 4) : 0
        case 16:  // noise
            s.f1.run(s.rand(), f * (0.25 + t * 8), 0.6 + c * 15, sr); o = s.f1.lp * 0.8
        case 17:  // twin peaks
            let n = s.rand(), q = 2 + t * 60
            s.f1.run(n, f, q, sr); s.f2.run(n, f * (1 + c * 3), q, sr)
            o = (s.f1.bp + s.f2.bp) * sqrtf(q) * 0.3
        default:  // toy
            s.cnt += 1
            if s.cnt >= 1 + Int(t * t * 40) { s.cnt = 0; s.held = Float(Int(p * 255) ^ Int(c * 255)) / 127.5 - 1 }
            o = s.held * 0.7
        }
        s.p = (p + dt).truncatingRemainder(dividingBy: 1)
        s.sub = (s.sub + dt / 2).truncatingRemainder(dividingBy: 1)
        if s.bits < 15.99 { let q = exp2f(s.bits); o = (o * q).rounded() / q }
        if s.rate > 1 { s.hold += 1; if s.hold >= s.rate { s.hold = 0; s.rh = o }; o = s.rh }
        let vca: Float = algo == 12 ? (s.stage != 0 ? 1 : max(e, 0)) : e
        s.on += (s.onTarget - s.on) * 0.003
        return o * vca * s.level * s.level * s.on
    }

    override func process(frames: Int, inputs: UnsafePointer<UnsafePointer<Float>>, connected: UInt64, ctx: ProcessContext) {
        let L = FiveBraidsLayout.self
        let newAlgo = clampIndex(params[0], L.algos.count)
        if newAlgo != algo {
            algo = newAlgo
            for s in v { s.buf.update(repeating: 0, count: 8192); s.lastHz = 0 }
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
                // a chord on the pitch cable: one note per voice (round again when there are fewer)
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
            s.timbre = params[b + 2]; s.colour = params[b + 3]; s.level = params[b + 4]
            let a = (params[b + 5] + 1) * 0.5 * .pi / 2
            s.gl = cosf(a); s.gr = sinf(a)
            s.attack = max(params[b + 6], 1) * 0.001
            s.drone = params[b + 7] >= 4990
            s.decay = max(params[b + 7], 10) * 0.001
            s.envAmt = params[b + 8]
            s.bits = params[b + 9]
            s.rate = max(Int(params[b + 10].rounded()), 1)
            if consumeTrigger(L.trigIndex(k)) { s.trig() }
            s.onTarget = params[L.onIndex(k)] > 0.5 ? 1 : 0
        }
        let oL = outputs[0], oR = outputs[1]
        let trigIn = inputs[1]
        // a voice whose own outlet is patched plays there (mono, before its pan) instead of in the L / R mix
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
            readouts[5 + k] = (algo == 12 && s.stage != 0 ? 1 : s.env) * s.level * s.onTarget
            readouts[10 + k] = Float(s.count % 1_000_000)
        }
    }
}
