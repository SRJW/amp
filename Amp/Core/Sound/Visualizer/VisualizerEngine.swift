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
    static let vectorscopeCount = 240
    static let particleCount = 420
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

    private(set) var waveform = [Float](repeating: 0, count: VisualizerEngine.wavePoints)
    private(set) var vectorscopePoints = [CGPoint](repeating: .zero, count: VisualizerEngine.vectorscopeCount)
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
            // Deterministic golden-ratio distribution across a downward dome (-165° .. -15° in screen space -> +15° .. +165°)
            let t = Float((Double(i) * 0.61803398875).truncatingRemainder(dividingBy: 1.0))
            let spread = Float.pi * (0.08 + 0.84 * t)
            let phase = Float((Double(i) * 0.38196601125).truncatingRemainder(dividingBy: 1.0))
            let size = CGFloat(1.6 + 1.8 * Float((i * 17) % 10) / 9.0)
            result.append(AudioParticle(
                x: 0.5,
                y: 0.22,
                size: size,
                alpha: 0.65,
                angle: spread,
                radius: phase * 0.35,
                speed: 0.28 + 0.52 * Float((i * 31) % 100) / 100.0,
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

    private func updateParticles(elapsed: Float, isActive: Bool) {
        let dt = min(max(elapsed, 1.0 / 120.0), 0.05)
        let spec = smoother.values
        let bassCount = max(min(10, spec.count), 1)
        var bassSum: Float = 0
        for i in 0..<bassCount { bassSum += spec[i] }
        let rawBass = bassSum / Float(bassCount)
        bassEnergy += (rawBass - bassEnergy) * min(1, dt * 14)

        let emitterX: CGFloat = 0.5
        let emitterY: CGFloat = 0.22
        let maxReach: Float = isActive ? (0.14 + bassEnergy * 0.72) : 0.09

        for i in particles.indices {
            var p = particles[i]
            let bandLevel = p.band < spec.count ? spec[p.band] : bassEnergy
            let drive = isActive ? (0.35 * bassEnergy + 0.65 * bandLevel) : 0.04

            p.radius += p.speed * (0.25 + drive * 1.45) * dt
            if p.radius > maxReach {
                // Respawn near the top-center core so particles continuously erupt on beats
                p.radius = Float((i * 13) % 19) / 220.0
            }

            let r = CGFloat(p.radius)
            let dx = CGFloat(cosf(p.angle)) * r * 0.62
            let dy = CGFloat(sinf(p.angle)) * r * 0.78
            p.x = (emitterX + dx).clamped(0.03, 0.97)
            p.y = (emitterY + dy).clamped(0.06, 0.94)
            let fade = max(0, 1.0 - Double(p.radius / max(maxReach, 0.12)))
            p.alpha = isActive ? (0.35 + 0.65 * Double(drive)) * (0.35 + 0.65 * fade) : 0.22 * fade
            particles[i] = p
        }
    }

    func reset() {
        smoother.clear()
        for i in waveform.indices { waveform[i] = 0 }
        for i in vectorscopePoints.indices { vectorscopePoints[i] = .zero }
        particles = Self.makeInitialParticles(count: Self.particleCount, bands: bandCount)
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

        // Goniometer / Vectorscope: 45-degree M/S rotation inside unit diamond
        let step = max(Self.waveWindow / Self.vectorscopeCount, 1)
        let invSqrt2: Float = 0.70710678
        let autoScale = min(max(0.82 / max(max(leftPeak, rightPeak), 0.08), 1.0), 4.0)
        for i in 0..<Self.vectorscopeCount {
            let idx = min(i * step, Self.waveWindow - 1)
            let l = leftSamples[idx] * autoScale
            let r = rightSamples[idx] * autoScale
            let x = CGFloat(((l - r) * invSqrt2).clamped(-1, 1))
            let y = CGFloat(((l + r) * invSqrt2).clamped(-1, 1))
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
            vectorscopePoints[i].x *= 0.85
            vectorscopePoints[i].y *= 0.85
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
