import Foundation

/// Lightweight pulse/BPM estimator used by Info & tags (`SongDetailsSheet`) when a track has no BPM tag.
enum AudioTempoDetector {
    static func detectBpm(slice: TransitionAudioSlice?) -> Int? {
        guard let slice, slice.rms.count >= 24, slice.durationMs >= 1_500 else { return nil }
        let count = slice.rms.count
        let binMs = slice.durationMs / Double(count)
        guard binMs > 5, binMs <= 120 else { return nil }

        var flux = [Double](repeating: 0, count: count)
        var maxFlux = 0.0
        for i in 1..<count {
            let dr = max(0, Double(slice.rms[i] - slice.rms[i - 1]))
            let dp = i < slice.peaks.count ? max(0, Double(slice.peaks[i] - slice.peaks[i - 1])) : 0
            let v = dr + 0.35 * dp
            flux[i] = v
            if v > maxFlux { maxFlux = v }
        }
        guard maxFlux > 1e-4 else { return nil }
        for i in 0..<count { flux[i] /= maxFlux }

        let minLag = max(2, Int((340.0 / binMs).rounded()))
        let maxLag = min(count / 2, Int((880.0 / binMs).rounded()))
        guard minLag <= maxLag else { return nil }

        var bestLag = minLag
        var bestScore = -1.0
        var lagScores = [Double](repeating: 0, count: maxLag + 1)

        for lag in minLag...maxLag {
            var corr = 0.0
            let pairs = count - lag
            guard pairs > 4 else { continue }
            for i in 0..<pairs { corr += flux[i] * flux[i + lag] }
            var normalized = corr / Double(pairs)
            let doubleLag = lag * 2
            if doubleLag < count - 4 {
                var corr2 = 0.0
                let pairs2 = count - doubleLag
                for i in 0..<pairs2 { corr2 += flux[i] * flux[i + doubleLag] }
                normalized += 0.35 * (corr2 / Double(pairs2))
            }
            lagScores[lag] = normalized
            if normalized > bestScore {
                bestScore = normalized
                bestLag = lag
            }
        }

        let confidence = min(1.0, max(0.0, bestScore * 3.2))
        guard confidence >= 0.24 else { return nil }

        var refinedLag = Double(bestLag)
        if bestLag > minLag && bestLag < maxLag {
            let y1 = lagScores[bestLag - 1]
            let y2 = lagScores[bestLag]
            let y3 = lagScores[bestLag + 1]
            let denom = 2.0 * (y1 - 2.0 * y2 + y3)
            if abs(denom) > 1e-9 {
                refinedLag += ((y1 - y3) / denom).clamped(-0.5, 0.5)
            }
        }

        let periodMs = refinedLag * binMs
        guard periodMs > 0 else { return nil }
        return Int((60_000.0 / periodMs).rounded())
    }
}
