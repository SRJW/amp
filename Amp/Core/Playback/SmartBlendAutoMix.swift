import Foundation

/// The 5 DJ Automix moves (ported from Yigder/Prism's MixMoves).
enum SmartBlendMove: String, Equatable, Sendable {
    case bassSwap
    case filterOut
    case echoOut
    case cut
    case blend

    var isEffect: Bool {
        switch self {
        case .filterOut, .echoOut, .cut: true
        case .bassSwap, .blend: false
        }
    }

    @MainActor
    var label: String {
        switch self {
        case .bassSwap: L("Bass Swap")
        case .filterOut: L("Filter Out")
        case .echoOut: L("Echo Out")
        case .cut: L("Cut")
        case .blend: L("Blend")
        }
    }
}

/// Live state of an active or imminent Smart Blend (Prism-style AutoMix) transition.
struct SmartBlendStatus: Equatable, Sendable {
    enum Phase: String, Equatable, Sendable {
        case preparing
        case mixing
    }

    let phase: Phase
    let tempoMatched: Bool
    let durationMs: Int
    let outgoingCutMs: Int
    let incomingStartMs: Int
    var move: SmartBlendMove = .blend
    var tempoRatio: Float? = nil

    @MainActor
    var badgeText: String {
        let syncSuffix: String = {
            guard tempoMatched else { return "" }
            if let tempoRatio, abs(tempoRatio - 1.0) >= 0.005 {
                return String(format: " · %.2f×", tempoRatio)
            }
            return " · BPM Sync"
        }()
        return "\(L("Smart Blend")) · \(move.label)\(syncSuffix)"
    }
}

/// Intelligent boundary analyzer and 5-move DJ Automix planner for `TransitionPreset.blend` (Smart Blend),
/// porting Prism's MixMoves (`Bass Swap`, `Filter Out`, `Echo Out`, `Cut`, `Blend`), edge fade/intro detection,
/// beat-grid phase alignment, anti-repetition rule, and anti-clipping gain scaling.
enum SmartBlendAutoMix {
    /// Smooth DJ S-curve for the outgoing track: holds full body through the first half while the
    /// incoming track filters in, swaps bass at t = 0.5, and glides smoothly to silence.
    static let smoothOutgoingCurve = VolumeCurve.of(
        (0.00, 1.00),
        (0.48, 0.96),
        (0.68, 0.80),
        (0.86, 0.36),
        (1.00, 0.00)
    )

    /// Smooth DJ S-curve for the incoming track: rises warmly over the first half while high-passed,
    /// reaching full body right as the center bass swap hands over the low frequencies.
    static let smoothIncomingCurve = VolumeCurve.of(
        (0.00, 0.00),
        (0.14, 0.36),
        (0.32, 0.80),
        (0.52, 0.96),
        (1.00, 1.00)
    )

    struct PulseEstimate: Equatable, Sendable {
        let periodMs: Double
        let phaseMs: Double
        let confidence: Double
    }

    struct AnalysisResult: Equatable, Sendable {
        let spec: TransitionSpec
        let tempoMatched: Bool
        let estimatedBeatPeriodMs: Double?
        let outgoingCutMs: Int
        let incomingStartMs: Int
        let durationMs: Int
        var move: SmartBlendMove = .blend
    }

    /// True when `spec` uses the automatic Smart Blend preset without custom user-drawn volume curves.
    static func isAutomaticBlend(_ spec: TransitionSpec) -> Bool {
        guard spec.preset == .blend else { return false }
        if VolumeShape.of(spec) == .overlap { return true }
        return spec.curve == .custom
            && spec.outgoingCurve == smoothOutgoingCurve
            && spec.incomingCurve == smoothIncomingCurve
    }

    /// Replaces the abrupt 3% overlap ramp on a stock `.blend` preset with the smooth AutoMix DJ envelope.
    static func smoothedSpec(from spec: TransitionSpec) -> TransitionSpec {
        guard isAutomaticBlend(spec) else { return spec }
        var out = spec
        out.curve = .custom
        out.outgoingCurve = smoothOutgoingCurve
        out.incomingCurve = smoothIncomingCurve
        return out
    }

    /// Pure, deterministic Prism-style Automix analyzer operating on pre-decoded boundary slices and optional BPM tags.
    static func analyze(
        spec: TransitionSpec,
        outgoingDurationMs: Int64,
        incomingDurationMs: Int64,
        outgoingSlice: TransitionAudioSlice?,
        incomingSlice: TransitionAudioSlice?,
        outgoingBpm: Int? = nil,
        incomingBpm: Int? = nil,
        recentMoves: [SmartBlendMove] = []
    ) -> AnalysisResult {
        var refined = smoothedSpec(from: spec)
        guard spec.preset == .blend, outgoingDurationMs > 2_000, incomingDurationMs > 2_000 else {
            return AnalysisResult(
                spec: refined,
                tempoMatched: false,
                estimatedBeatPeriodMs: nil,
                outgoingCutMs: refined.outgoingCutMs,
                incomingStartMs: refined.incomingStartMs,
                durationMs: refined.durationMs,
                move: .blend
            )
        }

        // 1. Smart Auto-Cue: trim quiet fade-out tails / dead air on the outgoing track
        if spec.outgoingCutMs == 0, let outgoingSlice {
            let autoCut = detectOutgoingCutMs(slice: outgoingSlice, trackDurationMs: outgoingDurationMs)
            if autoCut >= 200 {
                refined.outgoingCutMs = autoCut
            }
        }

        // 2. Smart Auto-Cue: skip leading dead air / silence before the first musical onset on the incoming track
        if spec.incomingStartMs == 0, let incomingSlice {
            let autoStart = detectIncomingStartMs(slice: incomingSlice, trackDurationMs: incomingDurationMs)
            if autoStart >= 120 {
                refined.incomingStartMs = autoStart
            }
        }

        // 3. Measure natural fade-out length & quiet intro length (Prism MixTempo edges)
        let fadeOutMs = outgoingSlice.map { detectFadeOutMs(slice: $0) } ?? 0
        let quietIntroMs = incomingSlice.map { detectQuietIntroMs(slice: $0) } ?? 0

        // 4. Beat-Grid & Tempo Analysis: bar-quantized duration + beat-phase alignment
        let outPulse = detectPulse(
            slice: outgoingSlice,
            activeEndMs: Double(outgoingDurationMs - Int64(refined.outgoingCutMs)),
            isOutgoing: true,
            hintBpm: outgoingBpm
        )
        let inPulse = detectPulse(
            slice: incomingSlice,
            activeStartMs: Double(refined.incomingStartMs),
            isOutgoing: false,
            hintBpm: incomingBpm
        )

        var tempoMatched = false
        var sharedBeatMs: Double?
        var incomingTempoRatio: Float?

        if let outPulse, let inPulse,
           let match = compatibleTempoMatch(outgoing: outPulse, incoming: inPulse) {
            tempoMatched = true
            sharedBeatMs = match.periodMs
            if abs(match.ratio - 1.0) >= 0.005 {
                incomingTempoRatio = match.ratio
            }

            // Quantize transition duration to the nearest musical phrase (2, 4, 8, 12, 16, or 24 beats)
            let quantized = quantizeDurationMs(
                requestedMs: spec.durationMs,
                beatPeriodMs: match.periodMs,
                outgoingPlayedMs: max(outgoingDurationMs - Int64(refined.outgoingCutMs), 0),
                incomingPlayedMs: max(incomingDurationMs - Int64(refined.incomingStartMs), 0)
            )
            refined.durationMs = quantized

            // Micro-align incomingStartMs so the incoming beat grid lands in phase with the outgoing beat grid
            if spec.incomingStartMs == 0, let outgoingSlice, let incomingSlice {
                let effectiveDuration = refined.effectiveDurationMs(
                    outgoingDurationMs: outgoingDurationMs,
                    incomingDurationMs: incomingDurationMs
                )
                let startAtMs = Double(refined.outgoingEndMs(outgoingDurationMs) - Int64(effectiveDuration))
                let alignedStart = alignIncomingBeatPhase(
                    baseIncomingStartMs: refined.incomingStartMs,
                    startAtMs: startAtMs,
                    beatPeriodMs: match.periodMs,
                    outgoingSlice: outgoingSlice,
                    outgoingPulse: outPulse,
                    incomingSlice: incomingSlice,
                    incomingPulse: inPulse,
                    incomingDurationMs: incomingDurationMs
                )
                refined.incomingStartMs = alignedStart
            }
        } else if let singlePulse = outPulse ?? inPulse, singlePulse.confidence >= 0.32 {
            // Even when only one track has a clear beat grid, quantize the blend duration to an even phrase of that beat
            sharedBeatMs = singlePulse.periodMs
            refined.durationMs = quantizeDurationMs(
                requestedMs: spec.durationMs,
                beatPeriodMs: singlePulse.periodMs,
                outgoingPlayedMs: max(outgoingDurationMs - Int64(refined.outgoingCutMs), 0),
                incomingPlayedMs: max(incomingDurationMs - Int64(refined.incomingStartMs), 0)
            )
        }

        // 5. Prism MixMoves.pick: select the optimal DJ move for this track pair (with anti-repetition)
        let chosenMove = pickMove(
            tempoMatched: tempoMatched,
            outgoingSteady: (outPulse?.confidence ?? 0) >= 0.35,
            fadeOutMs: fadeOutMs,
            quietIntroMs: quietIntroMs,
            recentMoves: recentMoves
        )

        // Apply Prism's move-specific DSP curves, filters, and Echo Out delay
        if isAutomaticBlend(spec) {
            refined = configureSpec(
                refined,
                for: chosenMove,
                beatPeriodMs: sharedBeatMs ?? outPulse?.periodMs
            )
        }
        refined.incomingTempoRatio = incomingTempoRatio

        return AnalysisResult(
            spec: refined,
            tempoMatched: tempoMatched,
            estimatedBeatPeriodMs: sharedBeatMs,
            outgoingCutMs: refined.outgoingCutMs,
            incomingStartMs: refined.incomingStartMs,
            durationMs: refined.durationMs,
            move: chosenMove
        )
    }

    // MARK: - Prism MixMoves Selection & DSP Shaping

    private static func pickMove(
        tempoMatched: Bool,
        outgoingSteady: Bool,
        fadeOutMs: Int,
        quietIntroMs: Int,
        recentMoves: [SmartBlendMove]
    ) -> SmartBlendMove {
        let first: SmartBlendMove
        if fadeOutMs >= 6_000 {
            first = .blend
        } else if tempoMatched {
            first = quietIntroMs >= 3_500 ? .filterOut : .bassSwap
        } else if outgoingSteady && fadeOutMs < 1_500 && quietIntroMs < 1_500 {
            first = .cut
        } else if outgoingSteady {
            first = .echoOut
        } else {
            first = .blend
        }

        // Anti-repetition: never play the same effect move 3 times in a row
        if first.isEffect, recentMoves.count >= 2,
           recentMoves[recentMoves.count - 1] == first,
           recentMoves[recentMoves.count - 2] == first {
            switch first {
            case .echoOut: return (fadeOutMs < 1_500 && quietIntroMs < 1_500) ? .cut : .blend
            case .cut: return .echoOut
            default: return .blend
            }
        }
        return first
    }

    private static func configureSpec(
        _ base: TransitionSpec,
        for move: SmartBlendMove,
        beatPeriodMs: Double?
    ) -> TransitionSpec {
        var out = base
        out.echoOutBeatMs = nil
        out.echoOutCatchAt = nil

        switch move {
        case .bassSwap:
            // Prism BASS_SWAP + fullScale anti-clipping headroom
            out.bassSwap = true
            out.bassSwapAt = 0.5
            out.filter = .highPassIn
            out.curve = .custom
            out.outgoingCurve = VolumeCurve.of(
                (0.00, 1.00), (0.35, 0.72), (0.50, 0.52), (0.75, 0.34), (1.00, 0.00)
            )
            out.incomingCurve = VolumeCurve.of(
                (0.00, 0.00), (0.25, 0.45), (0.50, 0.52), (0.75, 0.70), (1.00, 1.00)
            )

        case .filterOut:
            // Prism FILTER_OUT: sweep outgoing low-pass down while incoming high-pass opens up
            out.bassSwap = false
            out.filter = .highPassInLowPassOut
            out.curve = .custom
            out.outgoingCurve = VolumeCurve.of(
                (0.00, 1.00), (0.25, 0.62), (0.50, 0.50), (0.75, 0.35), (1.00, 0.00)
            )
            out.incomingCurve = VolumeCurve.of(
                (0.00, 0.00), (0.25, 0.38), (0.50, 0.50), (0.75, 0.72), (1.00, 1.00)
            )

        case .echoOut:
            // Prism ECHO_OUT: catch last beat on outgoing deck & repeat over 8 beats while incoming enters cleanly
            out.bassSwap = false
            out.filter = .none
            let beat = (beatPeriodMs ?? 500.0).clamped(300, 1_000)
            out.echoOutBeatMs = beat
            out.echoOutCatchAt = 0.14
            out.durationMs = TransitionSpec.clampDuration(Int((beat * 8).rounded()))
            out.curve = .custom
            out.outgoingCurve = VolumeCurve.of(
                (0.00, 1.00), (0.14, 0.85), (0.55, 0.55), (0.82, 0.25), (1.00, 0.00)
            )
            out.incomingCurve = VolumeCurve.of(
                (0.00, 0.00), (0.08, 0.78), (0.35, 0.90), (0.75, 0.98), (1.00, 1.00)
            )

        case .cut:
            // Prism CUT: crisp bar-quantized DJ cut
            out.bassSwap = false
            out.filter = .none
            let beat = (beatPeriodMs ?? 500.0).clamped(300, 800)
            out.durationMs = TransitionSpec.clampDuration(Int((beat * 2).rounded()))
            out = VolumeShape.centerCut.applyTo(out)

        case .blend:
            // Prism BLEND: smooth equal-power crossfade
            out.bassSwap = true
            out.bassSwapAt = 0.5
            out.filter = .highPassInOut
            out.curve = .custom
            out.outgoingCurve = smoothOutgoingCurve
            out.incomingCurve = smoothIncomingCurve
        }
        return out
    }

    private static func detectFadeOutMs(slice: TransitionAudioSlice) -> Int {
        let count = slice.rms.count
        guard count >= 12, slice.durationMs > 1_000 else { return 0 }
        let binMs = slice.durationMs / Double(count)
        let sorted = slice.rms.filter { $0 > 0.002 }.sorted()
        guard !sorted.isEmpty else { return 0 }
        let fullRef = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.85))]
        let quietThreshold = fullRef * 0.45
        var lastFullBin = count - 1
        while lastFullBin > 0 && slice.rms[lastFullBin] < quietThreshold {
            lastFullBin -= 1
        }
        return max(0, Int((Double(count - 1 - lastFullBin) * binMs).rounded()))
    }

    private static func detectQuietIntroMs(slice: TransitionAudioSlice) -> Int {
        let count = slice.rms.count
        guard count >= 12, slice.durationMs > 1_000 else { return 0 }
        let binMs = slice.durationMs / Double(count)
        let sorted = slice.rms.filter { $0 > 0.002 }.sorted()
        guard !sorted.isEmpty else { return 0 }
        let fullRef = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.85))]
        let fullThreshold = fullRef * 0.45
        var firstFullBin = 0
        while firstFullBin < count && slice.rms[firstFullBin] < fullThreshold {
            firstFullBin += 1
        }
        return max(0, Int((Double(firstFullBin) * binMs).rounded()))
    }

    // MARK: - Auto-Cue Detection

    /// Finds how many milliseconds of quiet fade-out or silence at the end of `slice` should be trimmed
    /// so the transition starts while the outgoing song still has musical energy.
    static func detectOutgoingCutMs(slice: TransitionAudioSlice, trackDurationMs: Int64) -> Int {
        let count = slice.rms.count
        guard count >= 8, slice.durationMs > 500 else { return 0 }
        let binMs = slice.durationMs / Double(count)

        // Estimate active body level from the earlier 65% of the window
        let bodyEnd = max(1, Int((Double(count) * 0.65).rounded()))
        let bodySamples = Array(slice.rms[0..<bodyEnd]).filter { $0 > 0.002 }.sorted()
        guard !bodySamples.isEmpty else { return 0 }
        let bodyRef = bodySamples[min(bodySamples.count - 1, Int(Double(bodySamples.count) * 0.72))]
        guard bodyRef >= 0.012 else { return 0 }

        // Threshold where the musical body has faded into a quiet tail (~ -36 dBFS or 16% of active body)
        let threshold = max(Float(0.014), min(Float(0.085), bodyRef * 0.16))

        var lastActiveBin = count - 1
        while lastActiveBin > 0 {
            let current = slice.rms[lastActiveBin]
            let prev = slice.rms[max(0, lastActiveBin - 1)]
            if current >= threshold && (prev >= threshold * 0.8 || count < 16) {
                break
            }
            lastActiveBin -= 1
        }

        // Leave ~250 ms of natural decay after the last energetic frame
        let rawCutMs = Double(count - 1 - lastActiveBin) * binMs - 250.0
        guard rawCutMs >= 200 else { return 0 }

        let maxAllowedCut = min(10_000, Int(trackDurationMs / 3))
        return Int(rawCutMs.rounded()).clamped(0, max(0, maxAllowedCut))
    }

    /// Finds how many milliseconds of leading silence or low noise at the start of `slice` should be skipped
    /// so the incoming track enters right on its first musical attack.
    static func detectIncomingStartMs(slice: TransitionAudioSlice, trackDurationMs: Int64) -> Int {
        let count = slice.rms.count
        guard count >= 8, slice.durationMs > 400 else { return 0 }
        let binMs = slice.durationMs / Double(count)

        let activeSamples = slice.rms.filter { $0 > 0.002 }.sorted()
        guard !activeSamples.isEmpty else { return 0 }
        let activeRef = activeSamples[min(activeSamples.count - 1, Int(Double(activeSamples.count) * 0.78))]
        guard activeRef >= 0.012 else { return 0 }

        let rmsThreshold = max(Float(0.012), min(Float(0.065), activeRef * 0.12))
        let peakThreshold = rmsThreshold * 2.1

        var firstOnsetBin = 0
        var found = false
        for i in 0..<count {
            let rmsOk = slice.rms[i] >= rmsThreshold
            let peakOk = i < slice.peaks.count && slice.peaks[i] >= peakThreshold
            if rmsOk || peakOk {
                firstOnsetBin = i
                found = true
                break
            }
        }
        guard found, firstOnsetBin > 0 else { return 0 }

        // Keep 1 bin (~25-40 ms) of pre-onset breath so the initial transient is never clipped
        let safeBin = max(0, firstOnsetBin - 1)
        let rawStartMs = Double(safeBin) * binMs
        guard rawStartMs >= 120 else { return 0 }

        let maxAllowedStart = min(5_000, Int(trackDurationMs / 4))
        return Int(rawStartMs.rounded()).clamped(0, max(0, maxAllowedStart))
    }

    // MARK: - Beat Grid & Tempo Estimation

    /// Folds any BPM into the fundamental [68, 175] BPM DJ mixing octave.
    static func foldedBeatPeriodMs(forBpm bpm: Int?) -> Double? {
        guard let bpm, (40...260).contains(bpm) else { return nil }
        var folded = Double(bpm)
        while folded < 68 { folded *= 2 }
        while folded > 175 { folded *= 0.5 }
        return 60_000.0 / folded
    }

    /// Estimates local beat period (ms), beat phase offset (ms from `slice.startMs`), and confidence
    /// from the onset flux envelope of a boundary audio slice and optional tag BPM.
    static func detectPulse(
        slice: TransitionAudioSlice?,
        activeStartMs: Double? = nil,
        activeEndMs: Double? = nil,
        isOutgoing: Bool,
        hintBpm: Int?
    ) -> PulseEstimate? {
        let hintPeriod = foldedBeatPeriodMs(forBpm: hintBpm)
        guard let slice, slice.rms.count >= 24, slice.durationMs >= 1_500 else {
            if let hintPeriod {
                return PulseEstimate(periodMs: hintPeriod, phaseMs: 0, confidence: 0.45)
            }
            return nil
        }

        let count = slice.rms.count
        let binMs = slice.durationMs / Double(count)
        guard binMs > 5, binMs <= 120 else {
            if let hintPeriod {
                return PulseEstimate(periodMs: hintPeriod, phaseMs: 0, confidence: 0.45)
            }
            return nil
        }

        let startBin: Int
        if let activeStartMs {
            startBin = Int(((activeStartMs - slice.startMs) / binMs).rounded()).clamped(0, count - 1)
        } else {
            startBin = 0
        }
        let endBin: Int
        if let activeEndMs {
            endBin = Int(((activeEndMs - slice.startMs) / binMs).rounded()).clamped(startBin + 1, count)
        } else {
            endBin = count
        }

        let windowCount = endBin - startBin
        guard windowCount >= 16 else {
            if let hintPeriod {
                return PulseEstimate(periodMs: hintPeriod, phaseMs: 0, confidence: 0.45)
            }
            return nil
        }

        // Half-wave rectified onset flux envelope
        var flux = [Double](repeating: 0, count: windowCount)
        var maxFlux = 0.0
        for i in 1..<windowCount {
            let idx = startBin + i
            let dr = max(0, Double(slice.rms[idx] - slice.rms[idx - 1]))
            let dp: Double
            if idx < slice.peaks.count {
                dp = max(0, Double(slice.peaks[idx] - slice.peaks[idx - 1]))
            } else {
                dp = 0
            }
            let v = dr + 0.35 * dp
            flux[i] = v
            if v > maxFlux { maxFlux = v }
        }

        guard maxFlux > 1e-4 else {
            if let hintPeriod {
                return PulseEstimate(periodMs: hintPeriod, phaseMs: 0, confidence: 0.40)
            }
            return nil
        }
        for i in 0..<windowCount { flux[i] /= maxFlux }

        let minLag = max(2, Int((340.0 / binMs).rounded()))
        let maxLag = min(windowCount / 2, Int((880.0 / binMs).rounded()))
        guard minLag <= maxLag else {
            if let hintPeriod {
                return PulseEstimate(periodMs: hintPeriod, phaseMs: 0, confidence: 0.40)
            }
            return nil
        }

        var energy = 0.0
        for v in flux { energy += v * v }
        guard energy > 1e-6 else { return nil }

        var bestLag = minLag
        var bestScore = -1.0
        var lagScores = [Double](repeating: 0, count: maxLag + 1)

        for lag in minLag...maxLag {
            var corr = 0.0
            let pairs = windowCount - lag
            guard pairs > 4 else { continue }
            for i in 0..<pairs {
                corr += flux[i] * flux[i + lag]
            }
            var normalized = corr / Double(pairs)
            // Harmonic reinforcement at 2x lag if available
            let doubleLag = lag * 2
            if doubleLag < windowCount - 4 {
                var corr2 = 0.0
                let pairs2 = windowCount - doubleLag
                for i in 0..<pairs2 {
                    corr2 += flux[i] * flux[i + doubleLag]
                }
                normalized += 0.35 * (corr2 / Double(pairs2))
            }
            // Prior boost if close to the track's known BPM tag
            if let hintPeriod {
                let lagMs = Double(lag) * binMs
                let relDiff = abs(lagMs - hintPeriod) / hintPeriod
                if relDiff <= 0.08 {
                    normalized *= 1.35
                }
            }
            lagScores[lag] = normalized
            if normalized > bestScore {
                bestScore = normalized
                bestLag = lag
            }
        }

        // Parabolic interpolation around bestLag for sub-bin BPM precision
        var refinedLag = Double(bestLag)
        if bestLag > minLag && bestLag < maxLag {
            let y1 = lagScores[bestLag - 1]
            let y2 = lagScores[bestLag]
            let y3 = lagScores[bestLag + 1]
            let denom = 2.0 * (y1 - 2.0 * y2 + y3)
            if abs(denom) > 1e-9 {
                let shift = ((y1 - y3) / denom).clamped(-0.5, 0.5)
                refinedLag += shift
            }
        }

        let detectedPeriodMs = refinedLag * binMs
        let periodMs: Double
        if let hintPeriod, abs(detectedPeriodMs - hintPeriod) / hintPeriod <= 0.10 {
            periodMs = hintPeriod
        } else {
            periodMs = hintPeriod ?? detectedPeriodMs
        }

        // Fold onset flux modulo the effective period lag so phaseMs and periodMs share the same grid
        let phaseLag = max(2, min(windowCount, Int((periodMs / binMs).rounded())))
        var phaseBins = [Double](repeating: 0, count: phaseLag)
        for i in 0..<windowCount {
            let absoluteBin = startBin + i
            phaseBins[absoluteBin % phaseLag] += flux[i]
        }
        var bestPhaseBin = 0
        var bestPhaseVal = -1.0
        for (idx, val) in phaseBins.enumerated() where val > bestPhaseVal {
            bestPhaseVal = val
            bestPhaseBin = idx
        }

        let phaseMs = Double(bestPhaseBin) * binMs
        let rawConfidence = min(1.0, max(0.0, bestScore * 3.2))
        let confidence = hintPeriod != nil ? max(rawConfidence, 0.45) : rawConfidence
        guard confidence >= 0.24 else { return nil }

        return PulseEstimate(periodMs: periodMs, phaseMs: phaseMs, confidence: confidence)
    }

    /// Returns the shared beat period (ms) and incoming playback tempo ratio if `outgoing` and `incoming`
    /// have compatible tempos (within 14% directly, or within 11% of a 2x / 0.5x double/half-time relationship).
    static func compatibleTempoMatch(outgoing: PulseEstimate, incoming: PulseEstimate) -> (periodMs: Double, ratio: Float)? {
        guard outgoing.confidence >= 0.24, incoming.confidence >= 0.24 else { return nil }
        let pOut = outgoing.periodMs
        let candidates = [incoming.periodMs, incoming.periodMs * 2.0, incoming.periodMs * 0.5]
        for candidate in candidates where (320.0...920.0).contains(candidate) {
            let diff = abs(pOut - candidate) / min(pOut, candidate)
            let tolerance = candidate == incoming.periodMs ? 0.14 : 0.11
            if diff <= tolerance {
                let ratio = Float(candidate / pOut).clamped(0.90, 1.10)
                return (periodMs: pOut, ratio: ratio)
            }
        }
        return nil
    }

    /// Returns the shared beat period (ms) if `outgoing` and `incoming` have compatible tempos.
    static func compatibleBeatPeriodMs(outgoing: PulseEstimate, incoming: PulseEstimate) -> Double? {
        compatibleTempoMatch(outgoing: outgoing, incoming: incoming)?.periodMs
    }

    /// Quantizes the requested transition duration to the nearest musical phrase multiple
    /// (4, 8, 12, 16, or 24 beats) within ±35% of the user's configured duration.
    static func quantizeDurationMs(
        requestedMs: Int,
        beatPeriodMs: Double,
        outgoingPlayedMs: Int64,
        incomingPlayedMs: Int64
    ) -> Int {
        guard beatPeriodMs >= 250, beatPeriodMs <= 1_200 else {
            return TransitionSpec.clampDuration(requestedMs)
        }
        let target = Double(requestedMs)
        let minAllowed = max(Double(TransitionSpec.minDurationMs), target * 0.65)
        let maxTrackHalf = Double(min(outgoingPlayedMs / 2, incomingPlayedMs / 2))
        let maxAllowed = min(Double(TransitionSpec.maxDurationMs), min(target * 1.35, max(minAllowed, maxTrackHalf)))

        let phraseMultiples: [Double] = [2, 4, 8, 12, 16, 24]
        var bestMs = target
        var bestDistance = Double.greatestFiniteMagnitude

        for beats in phraseMultiples {
            let candidate = beats * beatPeriodMs
            guard candidate >= minAllowed, candidate <= maxAllowed else { continue }
            let distance = abs(candidate - target)
            if distance < bestDistance {
                bestDistance = distance
                bestMs = candidate
            }
        }

        return TransitionSpec.clampDuration(Int(bestMs.rounded()))
    }

    /// Micro-adjusts `baseIncomingStartMs` so the incoming beat phase aligns with the outgoing beat grid at `startAtMs`.
    static func alignIncomingBeatPhase(
        baseIncomingStartMs: Int,
        startAtMs: Double,
        beatPeriodMs: Double,
        outgoingSlice: TransitionAudioSlice,
        outgoingPulse: PulseEstimate,
        incomingSlice: TransitionAudioSlice,
        incomingPulse: PulseEstimate,
        incomingDurationMs: Int64
    ) -> Int {
        guard beatPeriodMs >= 250, beatPeriodMs <= 1_000 else { return baseIncomingStartMs }

        let outOffset = startAtMs - outgoingSlice.startMs
        let outNextBeat = positiveMod(outgoingPulse.phaseMs - outOffset, beatPeriodMs)

        let inOffset = Double(baseIncomingStartMs) - incomingSlice.startMs
        let inNextBeat = positiveMod(incomingPulse.phaseMs - inOffset, beatPeriodMs)

        // Advance incomingStartMs by deltaForward so inNextBeat matches outNextBeat
        let deltaForward = positiveMod(inNextBeat - outNextBeat, beatPeriodMs)
        let deltaBackward = beatPeriodMs - deltaForward

        let maxAllowedStart = min(5_000, Int(incomingDurationMs / 4))
        let candidate: Int
        if deltaBackward < deltaForward && baseIncomingStartMs >= Int(deltaBackward.rounded()) {
            candidate = baseIncomingStartMs - Int(deltaBackward.rounded())
        } else if deltaForward <= min(450.0, beatPeriodMs * 0.65) {
            candidate = baseIncomingStartMs + Int(deltaForward.rounded())
        } else {
            candidate = baseIncomingStartMs
        }

        return candidate.clamped(0, max(0, maxAllowedStart))
    }

    private static func positiveMod(_ value: Double, _ modulus: Double) -> Double {
        guard modulus > 0 else { return 0 }
        let rem = value.truncatingRemainder(dividingBy: modulus)
        return rem >= 0 ? rem : rem + modulus
    }
}

/// Asynchronous cache that decodes only the short tail/head boundary windows for Smart Blend pairs.
actor SmartBlendAutoMixStore {
    static let shared = SmartBlendAutoMixStore()

    private struct CacheKey: Hashable {
        let outgoingURL: URL
        let incomingURL: URL
        let outgoingDurationMs: Int64
        let incomingDurationMs: Int64
        let outgoingModified: Int64
        let incomingModified: Int64
        let outgoingBpm: Int?
        let incomingBpm: Int?
        let durationMs: Int
        let outgoingCutMs: Int
        let incomingStartMs: Int
        let preset: String
        let curve: String
    }

    private var cache: [CacheKey: SmartBlendAutoMix.AnalysisResult] = [:]
    private var recentMoves: [SmartBlendMove] = []

    /// Outgoing tail window (last 15 s) and incoming head window (first 8 s).
    private static let outgoingWindowMs: Int64 = 15_000
    private static let incomingWindowMs: Int64 = 8_000

    func analyze(
        spec: TransitionSpec,
        outgoing: Song,
        incoming: Song
    ) async -> SmartBlendAutoMix.AnalysisResult {
        let key = CacheKey(
            outgoingURL: outgoing.url,
            incomingURL: incoming.url,
            outgoingDurationMs: outgoing.durationMs,
            incomingDurationMs: incoming.durationMs,
            outgoingModified: outgoing.dateModified,
            incomingModified: incoming.dateModified,
            outgoingBpm: outgoing.bpm,
            incomingBpm: incoming.bpm,
            durationMs: spec.durationMs,
            outgoingCutMs: spec.outgoingCutMs,
            incomingStartMs: spec.incomingStartMs,
            preset: spec.preset.rawValue,
            curve: spec.curve.rawValue
        )
        if let cached = cache[key] { return cached }

        let outStart = max(0, outgoing.durationMs - Self.outgoingWindowMs)
        let outRange = outStart..<max(outStart, outgoing.durationMs)
        let inEnd = min(incoming.durationMs, Self.incomingWindowMs)
        let inRange = 0..<max(0, inEnd)

        async let outSlice = outRange.count > 500
            ? TransitionAnalysisStore.shared.slice(url: outgoing.url, range: outRange, bins: 750)
            : nil
        async let inSlice = inRange.count > 400
            ? TransitionAnalysisStore.shared.slice(url: incoming.url, range: inRange, bins: 480)
            : nil

        let (resolvedOut, resolvedIn) = await (outSlice, inSlice)
        let result = SmartBlendAutoMix.analyze(
            spec: spec,
            outgoingDurationMs: outgoing.durationMs,
            incomingDurationMs: incoming.durationMs,
            outgoingSlice: resolvedOut,
            incomingSlice: resolvedIn,
            outgoingBpm: outgoing.bpm,
            incomingBpm: incoming.bpm,
            recentMoves: recentMoves
        )

        if !Task.isCancelled {
            if cache.count >= 16 { cache.removeAll(keepingCapacity: true) }
            cache[key] = result
            recentMoves.append(result.move)
            if recentMoves.count > 2 {
                recentMoves.removeFirst(recentMoves.count - 2)
            }
        }
        return result
    }
}
