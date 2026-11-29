import Foundation

/// tape: a tape machine. Record into it (or drop a file on it) and play it back at any speed, forwards or
/// backwards. Everything follows the speed the way real tape does: slower is lower *and* darker (the head's
/// high-frequency loss, the head bump and the hiss are all wavelengths on the tape, so they move with it),
/// the motor winds down and up (tape stops, spin-ups), and the transport wobbles (wow, flutter).
/// Saturation compresses the highs first (pre- / de-emphasis around it), quality goes from a worn cassette
/// to a studio machine, age adds dropouts and a wandering level.
public enum TapeLayout {
    // params
    public static let rec = 0, play = 1, stop = 2, rtz = 3, clear = 4
    public static let speed = 5, motor = 6, wow = 7, flutter = 8, drive = 9, quality = 10, hiss = 11, age = 12
    public static let loop = 13, level = 14, dry = 15, monitor = 16
    public static let mode = 17, sync = 18, loopTime = 19, keep = 20
    /// loop length choices (beats; 0 = free: the loop time row)
    public static let syncBeats: [Double] = [0, 1, 2, 4, 8, 16, 32, 64]
    // inputs: 0 L, 1 R, 2 speed (1 V/oct: 0.1 = twice as fast), 3 play (gate: high plays, low stops), 4 rec (gate)
    // readouts
    public static let posSlot = 0, lengthSlot = 1, speedSlot = 2, stateSlot = 3, levelSlot = 4, capacitySlot = 5
    public static let loopSlot = 6, beatsSlot = 7
    public static let seconds = 180.0

    public static func params() -> [ParamSpec] {
        [.trigger("rec", "REC"), .trigger("play", "PLAY"), .trigger("stop", "STOP"), .trigger("rtz", "|<"), .trigger("clear", "CLR"),
         ParamSpec("speed", "speed", -2, 2, 1, unit: "x"),
         ParamSpec("motor", "motor", 0.001, 10, 0.4, unit: "s", curve: .exponential),
         ParamSpec("wow", "wow", 0, 1, 0.15, unit: "%"),
         ParamSpec("flutter", "flutter", 0, 1, 0.15, unit: "%"),
         ParamSpec("drive", "saturation", 0, 1, 0.3, unit: "%"),
         ParamSpec("quality", "quality", 0, 1, 0.6, unit: "%"),
         ParamSpec("hiss", "hiss", 0, 1, 0.2, unit: "%"),
         ParamSpec("age", "age", 0, 1, 0, unit: "%"),
         .toggle("loop", "loop", true),
         ParamSpec("level", "level", 0, 1.5, 1, unit: "%"),
         ParamSpec("dry", "dry", 0, 1, 0, unit: "%"),
         .toggle("mon", "monitor rec", true),
         .choice("mode", "mode", ["reels", "tape loop"], def: 0),
         .choice("sync", "loop length", ["free", "1 beat", "2 beats", "1 bar", "2 bars", "4 bars", "8 bars", "16 bars"], def: 3),
         ParamSpec("ltime", "loop time", 0.1, 30, 4, unit: "s", curve: .exponential),
         ParamSpec("keep", "overdub", 0, 1, 0, unit: "%")]
    }
}

/// The UI's way to move the tape (seconds).
public protocol TapeTransport: AnyObject {
    var seekRequest: Double { get set }
    /// a hand on the tape: 0 none, 1 holding it (it brakes to a stop), 2 moving it (it follows `scrubSpeed`)
    var handMode: Int { get set }
    var scrubSpeed: Double { get set }
    /// bumped with each new scrub speed (no news for 60 ms: the hand has stopped)
    var scrubSerial: Int { get set }
}

/// The interpolation kernel: a Kaiser-windowed sinc, 8 zero crossings each side, 512 steps per sample.
enum TapeSinc {
    static let zeros = 8, res = 512, count = zeros * res + 2
    static let table: UnsafeMutablePointer<Float> = {
        let t = UnsafeMutablePointer<Float>.allocate(capacity: count)
        let beta = 7.0, fc = 0.92
        func i0(_ x: Double) -> Double {
            var s = 1.0, term = 1.0
            for k in 1..<32 { let h = x / (2 * Double(k)); term *= h * h; s += term }
            return s
        }
        let i0b = i0(beta)
        for i in 0..<count {
            let x = Double(i) / Double(res)
            if x >= Double(zeros) { t[i] = 0; continue }
            let a = Double.pi * fc * x
            let sinc = x == 0 ? fc : fc * sin(a) / a
            let r = x / Double(zeros)
            t[i] = Float(sinc * i0(beta * (max(0, 1 - r * r)).squareRoot()) / i0b)
        }
        return t
    }()
}

/// RBJ biquad (transposed direct form II).
struct TapeBiquad {
    var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
    var z1: Float = 0, z2: Float = 0
    @inline(__always) mutating func run(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
    mutating func set(_ c: (Float, Float, Float, Float, Float)) { (b0, b1, b2, a1, a2) = c }
    static func lowpass(_ f: Double, _ q: Double, _ sr: Double) -> (Float, Float, Float, Float, Float) {
        let w = 2 * Double.pi * f / sr, cw = cos(w), al = sin(w) / (2 * q), a0 = 1 + al
        return (Float((1 - cw) / 2 / a0), Float((1 - cw) / a0), Float((1 - cw) / 2 / a0), Float(-2 * cw / a0), Float((1 - al) / a0))
    }
    static func highpass(_ f: Double, _ q: Double, _ sr: Double) -> (Float, Float, Float, Float, Float) {
        let w = 2 * Double.pi * f / sr, cw = cos(w), al = sin(w) / (2 * q), a0 = 1 + al
        return (Float((1 + cw) / 2 / a0), Float(-(1 + cw) / a0), Float((1 + cw) / 2 / a0), Float(-2 * cw / a0), Float((1 - al) / a0))
    }
    static func peak(_ f: Double, _ q: Double, _ db: Double, _ sr: Double) -> (Float, Float, Float, Float, Float) {
        let A = pow(10, db / 40), w = 2 * Double.pi * f / sr, cw = cos(w), al = sin(w) / (2 * q), a0 = 1 + al / A
        return (Float((1 + al * A) / a0), Float(-2 * cw / a0), Float((1 - al * A) / a0), Float(-2 * cw / a0), Float((1 - al / A) / a0))
    }
}

final class TapeNode: DSPNode, SampleBufferNode, TapeTransport {
    private let cap: Int
    private let bufL: UnsafeMutablePointer<Float>
    private let bufR: UnsafeMutablePointer<Float>
    let loadGuard = LoadGuard()
    public private(set) var contentVersion = 0
    private var length = 0
    private var pos: Double = 0              // frames into the tape
    private var playing = false
    private var recording = false
    private var target: Double = 0           // the speed the motor heads for
    private var motorV: Double = 0           // the motor's speed (ramps at the motor time)
    private var v: Double = 0                // ... smoothed
    private var playGate = false, recGate = false
    private var held: (Float, Float) = (0, 0)
    // recording
    private var recPrev: (Float, Float) = (0, 0)
    private var recLP: (Float, Float, Float, Float) = (0, 0, 0, 0)
    // wow and flutter
    private var ph = (0.0, 0.31, 0.0, 0.57, 0.0)   // wow 1, wow 2, flutter 1, flutter 2, age wobble
    private var wowN1: Double = 0, wowN2: Double = 0, flN: Double = 0
    private var rng: UInt32 = 0x9E37_79B9
    // the tape's sound
    private var preL: Float = 0, preR: Float = 0, deL: Float = 0, deR: Float = 0
    private var bump = (TapeBiquad(), TapeBiquad()), lowCut = (TapeBiquad(), TapeBiquad())
    private var hf = (TapeBiquad(), TapeBiquad()), dc = (TapeBiquad(), TapeBiquad())
    private var hfPole: (Float, Float) = (0, 0)
    private var dropT: Double = 0, dropLen: Double = 0, dropDepth: Float = 0
    private var peak: Float = 0
    /// Main thread: jump here (seconds), or -1.
    public var seekRequest: Double = -1
    public var handMode = 0
    public var scrubSpeed: Double = 0
    public var scrubSerial = 0
    private var lastSerial = 0, sinceScrub = 0
    private var scrubTarget: Double = 0

    override init(spec: ModuleSpec, sampleRate: Double) {
        cap = Int(sampleRate * TapeLayout.seconds)
        bufL = .allocate(capacity: cap)          // untouched pages cost nothing until recorded into
        bufR = .allocate(capacity: cap)
        _ = TapeSinc.table
        super.init(spec: spec, sampleRate: sampleRate)
        dc.0.set(TapeBiquad.highpass(15, 0.7071, sampleRate)); dc.1 = dc.0
    }
    deinit { bufL.deallocate(); bufR.deallocate() }

    @inline(__always) private func noise() -> Float {
        rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5
        return Float(rng) / 2_147_483_648 - 1
    }

    /// The tape at `p` (frames), band-limited for speed `s` (≥ 1: the kernel widens so nothing aliases).
    /// `len`: the span the head runs over (wrapping there when looping); frames from `valid` on are blank tape.
    @inline(__always) private func read(_ p: Double, _ s: Double, _ loop: Bool, _ len: Int, _ valid: Int) -> (Float, Float) {
        guard len > 0 else { return (0, 0) }
        let half = Double(TapeSinc.zeros) * s
        let lo = Int((p - half).rounded(.up)), hi = Int((p + half).rounded(.down))
        let step = Double(TapeSinc.res) / s
        let t = TapeSinc.table
        var l: Float = 0, r: Float = 0
        var n = lo
        while n <= hi {
            let x = abs(Double(n) - p) * step
            let xi = Int(x)
            if xi < TapeSinc.count - 1 {
                var k = n
                if k < 0 || k >= len {
                    if loop { k %= len; if k < 0 { k += len } } else { n += 1; continue }
                }
                if k < valid {
                    let fr = Float(x - Double(xi))
                    let w = t[xi] + (t[xi + 1] - t[xi]) * fr
                    l += bufL[k] * w; r += bufR[k] * w
                }
            }
            n += 1
        }
        let g = Float(1 / s)
        return (l * g, r * g)
    }

    override func process(frames: Int, inputs: UnsafePointer<UnsafePointer<Float>>, connected: UInt64, ctx: ProcessContext) {
        let sr = sampleRate
        if consumeTrigger(TapeLayout.clear) { length = 0; pos = 0; recording = false; playing = false; contentVersion &+= 1 }
        if loadGuard.busy {
            for o in outputs { o.update(repeating: 0, count: frames) }
            return
        }
        // tape loop: a spliced loop of `span` frames (free, or a number of beats at the clock's tempo)
        let loopMode = params[TapeLayout.mode] > 0.5
        let beats = TapeLayout.syncBeats[clampIndex(params[TapeLayout.sync], TapeLayout.syncBeats.count)]
        let loopSecs = beats > 0 ? beats * ctx.samplesPerBeat / sr : Double(params[TapeLayout.loopTime])
        let span = loopMode ? min(max(safeInt(loopSecs * sr), Int(0.05 * sr)), cap) : length
        if loopMode && pos >= Double(span) { pos = pos.truncatingRemainder(dividingBy: Double(span)) }
        let speedK = Double(params[TapeLayout.speed])
        let motor = Double(params[TapeLayout.motor])
        let hasCV = isConnected(connected, 2)
        // clocked loops: at ½×, 1×, 2× … (either way) the loop is held in time with the clock
        let l2 = log2(max(abs(speedK), 1e-6))
        let hand = handMode
        if hand == 2 {
            if scrubSerial != lastSerial { lastSerial = scrubSerial; scrubTarget = min(max(scrubSpeed, -4), 4); sinceScrub = 0 }
            else { sinceScrub += frames; if Double(sinceScrub) > 0.06 * sr { scrubTarget = 0 } }
        }
        let brake = 1 / (0.6 * sr), scrubC = 1 - exp(-1 / (0.03 * sr))
        let lockable = hand == 0 && loopMode && beats > 0 && ctx.running && !hasCV && abs(speedK) >= 0.24 && abs(l2 - l2.rounded()) < 0.01
        func clockPos(_ b: Double) -> Double {
            var ph = (b * speedK / beats).truncatingRemainder(dividingBy: 1)
            if ph < 0 { ph += 1 }
            return ph * Double(span)
        }
        func startPlaying() {
            if !loopMode { if length > 0 { if !playing && pos >= Double(length) - 1 { pos = 0 }; playing = true }; return }
            if !playing && lockable && abs(motorV) < 1e-6 {
                // start ahead of where the clock says by what the motor loses winding up
                let lag = speedK * (motor > 0.005 ? abs(speedK) * motor / 2 : 0) * sr + speedK * 0.01 * sr
                var p = clockPos(ctx.beat[0]) + lag
                p = p.truncatingRemainder(dividingBy: Double(span)); if p < 0 { p += Double(span) }
                pos = p
            }
            playing = true
        }
        if consumeTrigger(TapeLayout.rtz) { pos = 0 }
        if consumeTrigger(TapeLayout.play) { startPlaying() }
        if consumeTrigger(TapeLayout.stop) { playing = false; if recording { recording = false; contentVersion &+= 1 } }
        if consumeTrigger(TapeLayout.rec) {
            recording.toggle()
            if recording { startPlaying(); playing = true; recPrev = (0, 0) } else { contentVersion &+= 1 }
        }
        if seekRequest >= 0 { pos = min(seekRequest * sr, Double(max(span - 1, 0))); seekRequest = -1 }

        let loop = loopMode || params[TapeLayout.loop] > 0.5
        let keep = Float(min(max(params[TapeLayout.keep], 0), 1))
        let wow = Double(params[TapeLayout.wow]), flutter = Double(params[TapeLayout.flutter])
        let drive = params[TapeLayout.drive], quality = Double(min(max(params[TapeLayout.quality], 0), 1))
        let hiss = params[TapeLayout.hiss], age = Double(params[TapeLayout.age])
        let level = params[TapeLayout.level], dry = params[TapeLayout.dry], monitor = params[TapeLayout.monitor] > 0.5
        let inL = inputs[0], inR = isConnected(connected, 1) ? inputs[1] : inputs[0]
        let cv = inputs[2]
        let hasPlay = isConnected(connected, 3), playIn = inputs[3]
        let hasRec = isConnected(connected, 4), recIn = inputs[4]
        let oL = outputs[0], oR = outputs[1]

        // per block: the speed-dependent tone (k = how fast the tape moves past the head, 1 = as recorded)
        let k = recording ? 1 : max(abs(v), 0.001)
        let nyq = sr * 0.45
        let bumpF = (35 + 75 * quality) * k
        let cb = TapeBiquad.peak(min(max(bumpF, 5), nyq), 1.0, 3.5 - 1.5 * quality, sr)
        bump.0.set(cb); bump.1.set(cb)
        let cl = TapeBiquad.highpass(min(max(bumpF * 0.45, 3), nyq), 0.7071, sr)
        lowCut.0.set(cl); lowCut.1.set(cl)
        let wobble = 1 - age * 0.6 * (0.5 + 0.5 * sin(ph.4))
        let hfF = min(max((4000 + 18000 * pow(quality, 1.5)) * k * wobble * (1 - 0.55 * age), 20), nyq)
        let ch = TapeBiquad.lowpass(hfF, 0.6, sr)
        hf.0.set(ch); hf.1.set(ch)
        let poleC = Float(1 - exp(-2 * Double.pi * hfF * 1.4 / sr))
        let emphC = Float(1 - exp(-2 * Double.pi * min(2500 * k, nyq) / sr))
        let recC = Float(1 - exp(-2 * Double.pi * min(0.45 * sr * min(abs(motorV), 1), nyq) / sr))
        let g = 1 + drive * 8 * Float(1 + (1 - quality) * 0.8), makeup = (1 + drive * 0.8) / g
        let emph: Float = 1
        let hissAmp = hiss * 0.012 * Float(0.4 + 1.2 * (1 - quality))
        // gentle at the bottom of each knob, drastic at the top: wow up to ±8 %, flutter ±1.5 %
        let wowD = 0.002 * (1 - quality) + 0.008 * wow + 0.07 * wow * wow
        let flD = 0.0005 * (1 - quality) + 0.003 * flutter + 0.012 * flutter * flutter
        let width = Float(0.65 + 0.35 * quality)
        let rate = motor > 0.005 ? 1 / (motor * sr) : 10.0
        let smooth = 1 - exp(-1 / (0.01 * sr))
        let wN = 2 * Double.pi * 1.5 / sr, fN = 2 * Double.pi * 30 / sr
        let wNorm = 1 / (wN / 2).squareRoot() * 0.9, fNorm = 1 / (fN / 2).squareRoot() * 0.6
        let dropRate = age * age * 12 / sr
        var pk: Float = 0

        for i in 0..<frames {
            if hasPlay {
                let gt = playIn[i]
                if !playGate && gt > 0.2 { playGate = true; startPlaying() }
                else if playGate && gt < 0.1 { playGate = false; playing = false }
            }
            if hasRec {
                let gt = recIn[i]
                if !recGate && gt > 0.2 { recGate = true; recording = true; startPlaying(); playing = true; recPrev = (inL[i], inR[i]) }
                else if recGate && gt < 0.1 { recGate = false; recording = false; contentVersion &+= 1 }
            }
            // the motor
            var tgt = playing ? speedK : 0
            if hasCV { tgt *= Double(exp2(min(max(cv[i], -0.5), 0.5) * 10)) }
            target = tgt
            if hand == 1 { motorV += min(max(-motorV, -brake), brake) }          // a hand holding the reel
            else if hand == 2 { motorV += (scrubTarget - motorV) * scrubC }      // the tape follows the hand
            else { motorV += min(max(target - motorV, -rate), rate) }
            v += (motorV - v) * smooth
            let av = abs(v)
            // wow and flutter: rates turn with the capstan, so they slow down with the tape
            let rk = max(av, 0.02)
            ph.0 += 2 * Double.pi * 0.55 * rk / sr; ph.1 += 2 * Double.pi * 0.9 * rk / sr
            ph.2 += 2 * Double.pi * 6.3 * rk / sr; ph.3 += 2 * Double.pi * 11.7 * rk / sr
            ph.4 += 2 * Double.pi * 0.4 * rk / sr
            if ph.0 > 2 * Double.pi { ph.0 -= 2 * Double.pi }
            if ph.1 > 2 * Double.pi { ph.1 -= 2 * Double.pi }
            if ph.2 > 2 * Double.pi { ph.2 -= 2 * Double.pi }
            if ph.3 > 2 * Double.pi { ph.3 -= 2 * Double.pi }
            if ph.4 > 2 * Double.pi { ph.4 -= 2 * Double.pi }
            let n0 = Double(noise())
            wowN1 += (n0 - wowN1) * wN; wowN2 += (wowN1 - wowN2) * wN
            flN += (Double(noise()) - flN) * fN
            let m = wowD * (0.6 * sin(ph.0) + 0.3 * sin(ph.1) + 0.5 * wowN2 * wNorm)
                  + flD * (0.6 * sin(ph.2) + 0.35 * sin(ph.3) + 0.5 * flN * fNorm)
            let ve = v * (1 + m)

            let xl = inL[i], xr = inR[i]
            var tl: Float = 0, tr: Float = 0
            if recording {
                // a tape loop plays while it records (sound on sound): what's there before the head writes
                if loopMode { (tl, tr) = read(pos, min(max(abs(ve), 1), 4), true, span, length) }
                // write what comes in at the head, across every frame the tape moved past it (slower than
                // as-recorded: filtered first, so it doesn't alias; it plays back higher at normal speed)
                recLP.0 += (xl - recLP.0) * recC; recLP.1 += (recLP.0 - recLP.1) * recC
                recLP.2 += (xr - recLP.2) * recC; recLP.3 += (recLP.2 - recLP.3) * recC
                let wl = abs(motorV) < 1 ? recLP.1 : xl, wr = abs(motorV) < 1 ? recLP.3 : xr
                let p0 = pos, p1 = pos + ve
                if loopMode {
                    // round and round the loop; new tape is blank, old tape keeps `overdub` of what was on it
                    var mpos = p1 > p0 ? Int(p0.rounded(.down)) + 1 : Int(p0.rounded(.up)) - 1
                    while p1 > p0 ? Double(mpos) <= p1 : Double(mpos) >= p1 {
                        let f = Float(abs((Double(mpos) - p0) / (p1 - p0)))
                        let nl = recPrev.0 + (wl - recPrev.0) * f, nr = recPrev.1 + (wr - recPrev.1) * f
                        var k = mpos % span; if k < 0 { k += span }
                        if k >= length {
                            if k > length { (bufL + length).update(repeating: 0, count: k - length); (bufR + length).update(repeating: 0, count: k - length) }
                            bufL[k] = nl; bufR[k] = nr
                            length = k + 1
                        } else {
                            bufL[k] = bufL[k] * keep + nl; bufR[k] = bufR[k] * keep + nr
                        }
                        mpos += p1 > p0 ? 1 : -1
                    }
                } else if p1 > p0 {
                    var mpos = Int(p0.rounded(.down)) + 1
                    while Double(mpos) <= p1 {
                        if mpos >= cap { recording = false; contentVersion &+= 1; break }
                        if mpos >= 0 {
                            let f = Float((Double(mpos) - p0) / (p1 - p0))
                            let nl = recPrev.0 + (wl - recPrev.0) * f, nr = recPrev.1 + (wr - recPrev.1) * f
                            if mpos < length { bufL[mpos] = bufL[mpos] * keep + nl; bufR[mpos] = bufR[mpos] * keep + nr }
                            else { bufL[mpos] = nl; bufR[mpos] = nr; length = mpos + 1 }
                        }
                        mpos += 1
                    }
                } else if p1 < p0 {
                    var mpos = Int(p0.rounded(.up)) - 1
                    while Double(mpos) >= p1 && mpos >= 0 {
                        if mpos < length {
                            let f = Float((p0 - Double(mpos)) / (p0 - p1))
                            bufL[mpos] = bufL[mpos] * keep + recPrev.0 + (wl - recPrev.0) * f
                            bufR[mpos] = bufR[mpos] * keep + recPrev.1 + (wr - recPrev.1) * f
                        }
                        mpos -= 1
                    }
                }
                recPrev = (wl, wr)
                if loopMode {
                    var p = p1.truncatingRemainder(dividingBy: Double(span)); if p < 0 { p += Double(span) }
                    pos = p
                } else { pos = max(p1, 0) }
                if monitor { tl += xl; tr += xr }
            } else if span > 0 {
                if av > 1e-5 {
                    held = read(pos, min(max(abs(ve), 1), 4), loop, span, length)
                    pos += ve
                    let len = Double(span)
                    if pos >= len { if loop { pos -= len } else { pos = len - 1; playing = false; motorV = 0; v = 0 } }
                    else if pos < 0 { if loop { pos += len } else { pos = 0; playing = false; motorV = 0; v = 0 } }
                }
                tl = held.0; tr = held.1
            }
            // clocked: nudge the loop toward where the clock says it is — slowly, so wow and flutter stay;
            // a jump (the clock restarting) puts it straight there
            if lockable && playing && abs(motorV - speedK) < 1e-4 {
                let L = Double(span), want = clockPos(ctx.beat[i])
                var err = want - pos
                if err > L / 2 { err -= L } else if err < -L / 2 { err += L }
                if abs(err) > max(L / 8, 0.25 * sr) { pos = want }
                else { pos += min(max(err * 2e-5, -0.005), 0.005) }
                if pos >= L { pos -= L } else if pos < 0 { pos += L }
            }

            // saturation: the highs pushed up into it and brought back down after, so they squash first
            preL += (tl - preL) * emphC; preR += (tr - preR) * emphC
            var sl = preL + (tl - preL) * (1 + emph), sr2 = preR + (tr - preR) * (1 + emph)
            sl = tanhf(sl * g) * makeup; sr2 = tanhf(sr2 * g) * makeup
            deL += (sl - deL) * emphC; deR += (sr2 - deR) * emphC
            var yl = deL + (sl - deL) / (1 + emph), yr = deR + (sr2 - deR) / (1 + emph)
            // hiss is on the tape too: it gets darker and stops with it
            let moving = recording ? 1 : Float(min(av, 1))
            if hissAmp > 0 && moving > 0 { yl += noise() * hissAmp * moving; yr += noise() * hissAmp * moving }
            // the playback head: its bump, the lows under it, the highs it can't read
            yl = lowCut.0.run(bump.0.run(yl)); yr = lowCut.1.run(bump.1.run(yr))
            yl = hf.0.run(yl); yr = hf.1.run(yr)
            hfPole.0 += (yl - hfPole.0) * poleC; hfPole.1 += (yr - hfPole.1) * poleC
            yl = hfPole.0; yr = hfPole.1
            // age: dropouts (spots on the tape: more of them, shorter, the faster it runs) and a wandering level
            if age > 0 {
                if dropLen <= 0 {
                    if Double(noise() * 0.5 + 0.5) < dropRate * av { dropLen = (0.015 + 0.105 * Double(noise() * 0.5 + 0.5)) * sr / max(av, 0.1); dropT = 0; dropDepth = 0.4 + 0.6 * (noise() * 0.5 + 0.5) }
                } else {
                    let s = Float(sin(Double.pi * dropT / dropLen))
                    let gd = 1 - dropDepth * s * s
                    yl *= gd; yr *= gd
                    dropT += 1
                    if dropT >= dropLen { dropLen = 0 }
                }
                let lv = Float(1 - age * 0.4 * (0.5 + 0.5 * sin(ph.4 * 0.77 + 1.3)))
                yl *= lv; yr *= lv
            }
            // a lo-fi tape is narrower; the electronics block DC (and what slows down below it fades out)
            let mid = (yl + yr) * 0.5, side = (yl - yr) * 0.5 * width
            yl = dc.0.run(mid + side); yr = dc.1.run(mid - side)
            let ol = yl * level, or = yr * level
            pk = max(pk, abs(ol), abs(or))
            oL[i] = xl * dry + ol
            oR[i] = xr * dry + or
        }
        if recording { contentVersion &+= 1 }
        peak = max(pk, peak * 0.8)
        readouts[TapeLayout.posSlot] = Float(pos / sr)
        readouts[TapeLayout.lengthSlot] = Float(Double(span) / sr)
        readouts[TapeLayout.loopSlot] = loopMode ? 1 : 0
        readouts[TapeLayout.beatsSlot] = loopMode ? Float(beats) : 0
        readouts[TapeLayout.speedSlot] = Float(v)
        readouts[TapeLayout.stateSlot] = recording ? 2 : (playing ? 1 : 0)
        readouts[TapeLayout.levelSlot] = peak
        readouts[TapeLayout.capacitySlot] = Float(TapeLayout.seconds)
    }

    // MARK: SampleBufferNode
    public var waveBuffer: UnsafeMutablePointer<Float> { bufL }
    public var waveBufferR: UnsafeMutablePointer<Float> { bufR }
    public var waveLength: Int { length }
    public var waveRecording: Bool { recording }
    public var bufferCapacity: Int { cap }
    public func snapshot() -> StereoAudio {
        guard length > 0 else { return StereoAudio() }
        return StereoAudio(left: Array(UnsafeBufferPointer(start: bufL, count: length)),
                           right: Array(UnsafeBufferPointer(start: bufR, count: length)))
    }
    public func load(_ audio: StereoAudio) {
        loadGuard.whileBusy {
            let n = min(audio.count, cap)
            audio.copy(into: bufL, bufR, count: n)
            length = n; pos = 0; recording = false; playing = false; motorV = 0; v = 0
            contentVersion &+= 1
        }
    }
}
