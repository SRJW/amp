import Accelerate
import CoreGraphics
import Foundation

enum VisualizerMode: String, CaseIterable, Codable {
    case spectrumBars = "SPECTRUM_BARS"
    case vectorscope = "VECTORSCOPE"
    case vuMeter = "VU_METER"
    case oscilloscope = "OSCILLOSCOPE"
    case particles = "PARTICLES"

    var label: String {
        switch self {
        case .spectrumBars: "Spectrum"
        case .vectorscope: "Vectorscope"
        case .vuMeter: "VU Meter"
        case .oscilloscope: "Waveform"
        case .particles: "Particles"
        }
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if raw == "CIRCULAR_SPECTRUM" {
            self = .spectrumBars
        } else if let mode = Self(rawValue: raw) {
            self = mode
        } else {
            self = .spectrumBars
        }
    }
}

/// How strongly the visualizer reacts: how much loudness range fills the display.
enum VisualizerSensitivity: String, CaseIterable, Codable {
    case low = "LOW"
    case normal = "NORMAL"
    case high = "HIGH"
}

/// How quickly levels follow the music.
enum VisualizerSmoothing: String, CaseIterable, Codable {
    case responsive = "RESPONSIVE"
    case balanced = "BALANCED"
    case smooth = "SMOOTH"
}

struct VisualizerSettings: Equatable, Codable {
    var mode: VisualizerMode = .spectrumBars
    var sensitivity: VisualizerSensitivity = .normal
    var smoothing: VisualizerSmoothing = .balanced
    var reduceMotion = false
}

enum VisualizerStatus {
    /// Showing the music that is playing.
    case active
    /// Playback paused or stopped: levels settle to rest.
    case paused
    /// Playing, no samples yet.
    case waiting
    /// Playing, but nothing arrives.
    case unavailable
}

/// Studio-grade audio analyzer: reads the most recent stereo window of what the engine played,
/// producing a smoothed logarithmic FFT spectrum, stereo peak/LUFS levels, ballistic VU needle,
/// stereo phase correlation, and goniometer (L/R) points via Accelerate (`vDSP`).
final class VisualizerEngine {
    struct AudioParticle {
        /// Normalized position in the analyzer card (0..1, 0..1)
        var x: CGFloat
        var y: CGFloat
        var size: CGFloat
        var alpha: Double
        /// Polar angle in radians (fanning downward/outward from top-center emitter)
        var angle: Float
        /// Normalized radial distance from emitter (0..1)
        var radius: Float
        var speed: Float
        var band: Int
    }

    static let defaultBands = 72
    static let wavePoints = 256
    static let vectorscopeCount = 512
    static let vectorscopeHistoryFrames = 5
    static let particleCount = 560
    private static let waveWindow = 1024
    private static let waveStep = waveWindow / wavePoints
    private static let waveRestFactor: Float = 0.85
    private static let unavailableAfter: TimeInterval = 2
    private static let floorDb: Float = -60

    let bandCount: Int
    private let tap: AudioTap
    private let smoother: LevelSmoother
    private var target: [Float]
    private var samples = [Float](repeating: 0, count: SpectrumAnalyzer.defaultFftSize)
    private var leftSamples = [Float](repeating: 0, count: waveWindow)
    private var rightSamples = [Float](repeating: 0, count: waveWindow)
    private var waveSamples = [Float](repeating: 0, count: waveWindow)
    private var waveNormalized = [Float](repeating: 0, count: waveWindow)
    private let waveGain = WaveformGain()
    private var analyzer: SpectrumAnalyzer?
    private var dynamicRangeDb = SpectrumAnalyzer.defaultDynamicRangeDb
    private var lastTime: TimeInterval = 0
    private var waitingSince: TimeInterval = 0
    private var vuLinear: Float = 0
    private var bassEnergy: Float = 0
    private var particleWriteIndex = 0
    private var particleSeed: UInt32 = 0x1234_5678

    private(set) var waveform = [Float](repeating: 0, count: VisualizerEngine.wavePoints)
    private(set) var vectorscopePoints = [CGPoint](repeating: .zero, count: VisualizerEngine.vectorscopeCount)
    private(set) var vectorscopeHistory: [[CGPoint]] = []
    private(set) var particles: [AudioParticle] = []
    private(set) var leftLevelDb: Float = VisualizerEngine.floorDb
    private(set) var rightLevelDb: Float = VisualizerEngine.floorDb
    private(set) var leftPeakHoldDb: Float = VisualizerEngine.floorDb
    private(set) var rightPeakHoldDb: Float = VisualizerEngine.floorDb
    private(set) var momentaryLufs: Float = VisualizerEngine.floorDb
    /// Classic analog VU needle reading in VU (-20 .. +3), where 0 VU = -14 dBFS.
    private(set) var vuDb: Float = -20
    /// Stereo phase correlation (-1.0 = out of phase, 0 = wide stereo, +1.0 = mono/in-phase).
    private(set) var stereoCorrelation: Float = 1.0
    private(set) var status: VisualizerStatus = .waiting

    var spectrum: [Float] { smoother.values }
    var bandCenterHz: [Float]? { analyzer?.bandCenterHz }

    /// Seconds between a sample reaching the tap and it being heard.
    var outputLatency: TimeInterval = 0.05

    init(tap: AudioTap, bandCount: Int = VisualizerEngine.defaultBands) {
        self.tap = tap
        self.bandCount = bandCount
        smoother = LevelSmoother(size: bandCount)
        target = Array(repeating: 0, count: bandCount)
        particles = Self.makeInitialParticles(count: Self.particleCount, bands: bandCount)
    }

    private static func makeInitialParticles(count: Int, bands: Int) -> [AudioParticle] {
        var result: [AudioParticle] = []
        result.reserveCapacity(count)
        for i in 0..<count {
            let t = Float((Double(i) * 0.61803398875).truncatingRemainder(dividingBy: 1.0))
            let panAngle = (t * 2.0 - 1.0) * (Float.pi * 0.46)
            result.append(AudioParticle(
                x: 0.5,
                y: 0.90,
                size: 1.6,
                alpha: 0,
                angle: panAngle,
                radius: 0.25,
                speed: 0,
                band: i % max(bands, 1)
            ))
        }
        return result
    }

    func apply(_ settings: VisualizerSettings) {
        let (attack, release): (Float, Float)
        switch settings.smoothing {
        case .responsive: (attack, release) = (0.02, 0.12)
        case .balanced: (attack, release) = (LevelSmoother.defaultAttack, LevelSmoother.defaultRelease)
        case .smooth: (attack, release) = (0.08, 0.5)
        }
        smoother.attackSeconds = attack
        smoother.releaseSeconds = settings.reduceMotion ? release * 1.6 : release
        switch settings.sensitivity {
        case .low: dynamicRangeDb = 60
        case .normal: dynamicRangeDb = SpectrumAnalyzer.defaultDynamicRangeDb
        case .high: dynamicRangeDb = 38
        }
        analyzer?.dynamicRangeDb = dynamicRangeDb
    }

    func update(now: TimeInterval, isPlaying: Bool) {
        let elapsed = lastTime == 0 ? 0 : Float(now - lastTime)
        lastTime = now
        let heard = isPlaying && readHeardWindow()
        status = statusFor(isPlaying: isPlaying, heard: heard, now: now)
        if heard {
            let active = analyzerFor(tap.currentSampleRate)
            active.analyze(samples, into: &target, elapsedSeconds: elapsed)
            waveGain.normalize(waveSamples, count: Self.waveWindow, into: &waveNormalized, elapsedSeconds: elapsed)
            for i in 0..<Self.wavePoints { waveform[i] = waveNormalized[i * Self.waveStep] }
            updateStudioMeters(elapsed: elapsed)
        } else {
            for i in target.indices { target[i] = 0 }
            for i in waveform.indices { waveform[i] *= Self.waveRestFactor }
            decayStudioMeters(elapsed: elapsed)
        }
        smoother.update(target, elapsedSeconds: elapsed)
        updateParticles(elapsed: elapsed, isActive: heard)
    }

    private func nextUnitRandom() -> Float {
        particleSeed = particleSeed &* 1_664_525 &+ 1_013_904_223
        return Float((particleSeed >> 8) & 0xFFFF) / 65535.0
    }

    private func updateParticles(elapsed: Float, isActive: Bool) {
        guard !particles.isEmpty else { return }
        let dt = min(max(elapsed, 1.0 / 120.0), 0.05)
        let decay = Double(exp(-dt * (isActive ? 6.8 : 10.0)))

        for i in particles.indices where particles[i].alpha > 0.005 {
            var p = particles[i]
            p.alpha *= decay
            p.radius = min(1.04, p.radius + dt * 0.045)
            let screenAngle = -Float.pi / 2 + p.angle
            p.x = (0.5 + CGFloat(cosf(screenAngle) * p.radius) * 0.44).clamped(0.02, 0.98)
            p.y = (0.90 + CGFloat(sinf(screenAngle) * p.radius) * 0.78).clamped(0.04, 0.96)
            particles[i] = p
        }

        guard isActive else { return }

        // Plot live L/R stereo field in polar coordinates (-90° Left .. 0° Center .. +90° Right)
        let spawnCount = 56
        let strideStep = max(Self.waveWindow / spawnCount, 1)
        for s in 0..<spawnCount {
            let idx = s * strideStep
            let l = leftSamples[idx]
            let r = rightSamples[idx]
            let absL = abs(l)
            let absR = abs(r)
            let mag = sqrtf(l * l + r * r) * 0.70710677
            guard mag >= 0.008 else { continue }

            let sumAbs = absL + absR
            let balance = (absR - absL) / max(sumAbs, 1e-5)
            let angleJitter = (nextUnitRandom() - 0.5) * 0.055
            let panAngle = (balance * (Float.pi * 0.47) + angleJitter).clamped(-Float.pi * 0.49, Float.pi * 0.49)

            let db = 20 * log10f(max(mag, 1e-4))
            let normMag = ((db + 48) / 48).clamped(0, 1)
            let radiusJitter = (nextUnitRandom() - 0.5) * 0.05
            let radius = (0.24 + normMag * 0.72 + radiusJitter).clamped(0.16, 0.98)

            let screenAngle = -Float.pi / 2 + panAngle
            let px = (0.5 + CGFloat(cosf(screenAngle) * radius) * 0.44).clamped(0.02, 0.98)
            let py = (0.90 + CGFloat(sinf(screenAngle) * radius) * 0.78).clamped(0.04, 0.96)

            particles[particleWriteIndex] = AudioParticle(
                x: px,
                y: py,
                size: CGFloat(1.35 + 0.95 * normMag),
                alpha: 0.72 + 0.28 * Double(normMag),
                angle: panAngle,
                radius: radius,
                speed: 0,
                band: 0
            )
            particleWriteIndex = (particleWriteIndex + 1) % particles.count
        }
    }

    func reset() {
        smoother.clear()
        for i in waveform.indices { waveform[i] = 0 }
        for i in vectorscopePoints.indices { vectorscopePoints[i] = .zero }
        vectorscopeHistory.removeAll(keepingCapacity: true)
        particles = Self.makeInitialParticles(count: Self.particleCount, bands: bandCount)
        particleWriteIndex = 0
        waveGain.reset()
        analyzer?.reset()
        leftLevelDb = Self.floorDb
        rightLevelDb = Self.floorDb
        leftPeakHoldDb = Self.floorDb
        rightPeakHoldDb = Self.floorDb
        momentaryLufs = Self.floorDb
        vuLinear = 0
        vuDb = -20
        bassEnergy = 0
        stereoCorrelation = 1.0
        lastTime = 0
        waitingSince = 0
    }

    private func updateStudioMeters(elapsed: Float) {
        let n = vDSP_Length(Self.waveWindow)
        var leftRms: Float = 0
        var rightRms: Float = 0
        var leftPeak: Float = 0
        var rightPeak: Float = 0
        var dotProduct: Float = 0
        var leftEnergy: Float = 0
        var rightEnergy: Float = 0

        vDSP_rmsqv(leftSamples, 1, &leftRms, n)
        vDSP_rmsqv(rightSamples, 1, &rightRms, n)
        vDSP_maxmgv(leftSamples, 1, &leftPeak, n)
        vDSP_maxmgv(rightSamples, 1, &rightPeak, n)
        vDSP_dotpr(leftSamples, 1, rightSamples, 1, &dotProduct, n)
        vDSP_svesq(leftSamples, 1, &leftEnergy, n)
        vDSP_svesq(rightSamples, 1, &rightEnergy, n)

        let dt = max(elapsed, 1.0 / 120.0)
        let lDb = Self.toDb(leftRms)
        let rDb = Self.toDb(rightRms)
        let alpha = 1 - exp(-dt / 0.08)
        leftLevelDb += (lDb - leftLevelDb) * alpha
        rightLevelDb += (rDb - rightLevelDb) * alpha

        let lPeakDb = Self.toDb(leftPeak)
        let rPeakDb = Self.toDb(rightPeak)
        let peakDecay = dt * 16
        leftPeakHoldDb = max(lPeakDb, leftPeakHoldDb - peakDecay)
        rightPeakHoldDb = max(rPeakDb, rightPeakHoldDb - peakDecay)

        // Stereo power -> momentary LUFS approximation (-0.691 + 10*log10(L^2 + R^2))
        let meanPower = max((leftEnergy + rightEnergy) / Float(Self.waveWindow), 1e-10)
        let rawLufs = max(-0.691 + 10 * log10f(meanPower), Self.floorDb)
        let lufsAlpha = 1 - exp(-dt / 0.25)
        momentaryLufs += (rawLufs - momentaryLufs) * lufsAlpha

        // Classic 300ms VU ballistics referenced to -14 dBFS = 0 VU
        let stereoRms = sqrt(max((leftRms * leftRms + rightRms * rightRms) * 0.5, 0))
        let vuAlpha = 1 - exp(-dt / 0.22)
        vuLinear += (stereoRms - vuLinear) * vuAlpha
        let vuDbfs = Self.toDb(vuLinear)
        vuDb = (vuDbfs + 14).clamped(-20, 3)

        // Stereo phase correlation (-1..+1)
        let denom = sqrt(max(leftEnergy * rightEnergy, 1e-12))
        let rawCorr = (dotProduct / denom).clamped(-1, 1)
        let corrAlpha = 1 - exp(-dt / 0.12)
        stereoCorrelation += (rawCorr - stereoCorrelation) * corrAlpha

        // Goniometer / Vectorscope: 45-degree M/S projection guaranteed inside unit diamond (|x| + |y| <= 1)
        if !vectorscopePoints.isEmpty {
            vectorscopeHistory.append(vectorscopePoints)
            if vectorscopeHistory.count > Self.vectorscopeHistoryFrames {
                vectorscopeHistory.removeFirst(vectorscopeHistory.count - Self.vectorscopeHistoryFrames)
            }
        }
        let start = max(Self.waveWindow - Self.vectorscopeCount, 0)
        let autoScale = min(max(0.88 / max(max(leftPeak, rightPeak), 0.08), 1.0), 3.2)
        for i in 0..<Self.vectorscopeCount {
            let idx = min(start + i, Self.waveWindow - 1)
            let l = (leftSamples[idx] * autoScale).clamped(-1, 1)
            let r = (rightSamples[idx] * autoScale).clamped(-1, 1)
            let x = CGFloat((r - l) * 0.5)
            let y = CGFloat((l + r) * 0.5)
            vectorscopePoints[i] = CGPoint(x: x, y: y)
        }
    }

    private func decayStudioMeters(elapsed: Float) {
        let dt = max(elapsed, 1.0 / 60.0)
        let decay = dt * 28
        leftLevelDb = max(Self.floorDb, leftLevelDb - decay)
        rightLevelDb = max(Self.floorDb, rightLevelDb - decay)
        leftPeakHoldDb = max(Self.floorDb, leftPeakHoldDb - decay)
        rightPeakHoldDb = max(Self.floorDb, rightPeakHoldDb - decay)
        momentaryLufs = max(Self.floorDb, momentaryLufs - decay * 0.7)
        let vuAlpha = 1 - exp(-dt / 0.25)
        vuLinear *= (1 - vuAlpha)
        vuDb += (-20 - vuDb) * vuAlpha
        for i in vectorscopePoints.indices {
            vectorscopePoints[i].x *= 0.82
            vectorscopePoints[i].y *= 0.82
        }
        if !vectorscopeHistory.isEmpty {
            vectorscopeHistory.removeFirst()
        }
    }

    private static func toDb(_ linear: Float) -> Float {
        guard linear > 1e-6 else { return floorDb }
        return max(20 * log10f(linear), floorDb)
    }

    private func statusFor(isPlaying: Bool, heard: Bool, now: TimeInterval) -> VisualizerStatus {
        if !isPlaying || heard {
            waitingSince = 0
            return heard ? .active : .paused
        }
        if waitingSince == 0 { waitingSince = now }
        return now - waitingSince > Self.unavailableAfter ? .unavailable : .waiting
    }

    private func readHeardWindow() -> Bool {
        let rate = tap.currentSampleRate
        guard rate > 0, tap.lastWriteTime > 0 else { return false }
        let latencyFrames = Int64(outputLatency * Double(rate))
        let ok = tap.read(into: &samples, count: samples.count, framesBeforeNewest: latencyFrames)
        if ok {
            for i in 0..<Self.waveWindow { waveSamples[i] = samples[samples.count - Self.waveWindow + i] }
            _ = tap.readStereo(left: &leftSamples, right: &rightSamples, count: Self.waveWindow, framesBeforeNewest: latencyFrames)
        }
        return ok
    }

    private func analyzerFor(_ sampleRate: Int) -> SpectrumAnalyzer {
        if let analyzer, analyzer.sampleRate == sampleRate { return analyzer }
        let made = SpectrumAnalyzer(sampleRate: sampleRate, bandCount: bandCount)
        made.dynamicRangeDb = dynamicRangeDb
        analyzer = made
        return made
    }
}
