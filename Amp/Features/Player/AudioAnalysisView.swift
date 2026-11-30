import SwiftUI
import UIKit

/// Native themed List sections for Spek Spectrogram, Spectral Cutoff, Stereo Phase,
/// Silence/Gaps, DR Meter, and ITU-R BS.1770-4 / EBU R128 Loudness.
/// Matches the exact visual style of AudioDetailsView ("Audio details") and SongDetailsSheet ("Music information").
struct AudioAnalysisSections: View {
    let song: Song
    let externalResult: AudioAnalysisResult?
    let externalProgress: Double
    let externalFailed: Bool
    @Environment(PlayerController.self) private var player: PlayerController?
    @Environment(\.palette) private var palette
    @State private var channelMode: SpectrogramChannelMode = .all
    @State private var scaleMode: SpectrogramFrequencyScale = .logarithmic
    @State private var activeTooltip: MetricTooltip?

    private struct MetricTooltip: Identifiable {
        let id = UUID()
        let title: String
        let description: String
    }

    private static let numberFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f
    }()

    init(
        song: Song,
        externalResult: AudioAnalysisResult? = nil,
        externalProgress: Double = 0,
        externalFailed: Bool = false
    ) {
        self.song = song
        self.externalResult = externalResult ?? SpekAudioAnalysisStore.shared.cachedResult(for: song)
        self.externalProgress = externalProgress
        self.externalFailed = externalFailed
    }

    private var effectiveResult: AudioAnalysisResult? {
        externalResult ?? SpekAudioAnalysisStore.shared.cachedResult(for: song)
    }

    var body: some View {
        let r = effectiveResult
        Group {
            // Section 1: Spek Spectrogram + Band Energy
            Section {
                if let r {
                    VStack(alignment: .leading, spacing: 12) {
                        // Top Controls Row: All | L | R on left, Log | Linear (Spek) on right
                        HStack(spacing: 6) {
                            HStack(spacing: 6) {
                                ForEach(SpectrogramChannelMode.allCases) { mode in
                                    if mode == .all || r.channelCount > 1 {
                                        pillButton(
                                            title: mode.rawValue,
                                            selected: channelMode == mode
                                        ) {
                                            channelMode = mode
                                        }
                                    }
                                }
                            }
                            Spacer(minLength: 6)
                            HStack(spacing: 4) {
                                ForEach(SpectrogramFrequencyScale.allCases) { mode in
                                    pillButton(
                                        title: mode.rawValue,
                                        selected: scaleMode == mode,
                                        compact: true
                                    ) {
                                        scaleMode = mode
                                    }
                                }
                            }
                        }

                        spectrogramPlot(r)

                        if r.isSuspectedTranscode {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(L("Lossless container has a hard spectral shelf at %@ (possible lossy transcode).", r.spectralCutoffText))
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurface)
                            }
                            .padding(10)
                            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }

                        Divider()

                        threeColumnGrid(
                            col1: (L("Bass"), String(format: "%.1f dB", r.bassDb), (L("Bass (20–250 Hz)"), L("Integrated spectral power in the low-frequency fundamental and bass region."))),
                            col2: (L("Mid"), String(format: "%.1f dB", r.midDb), (L("Mid (250 Hz–4 kHz)"), L("Integrated spectral power across vocals and core musical instruments."))),
                            col3: (L("Treble"), String(format: "%.1f dB", r.trebleDb), (L("Treble (4–20 kHz)"), L("Integrated spectral power across high-frequency harmonics, air, and cymbals.")))
                        )

                        threeColumnGrid(
                            col1: (L("Subsonic"), String(format: "%.1f dB", r.subsonicDb), (L("Subsonic (< 20 Hz)"), L("Infra-bass energy below 20 Hz."))),
                            col2: (L("Nyquist"), formatKhz(r.nyquistHz / 1000.0), (L("Nyquist Frequency"), L("Half of the sample rate (fs / 2). The highest frequency representable without aliasing."))),
                            col3: (L("Spectral Cutoff"), r.spectralCutoffText, (L("Spectral Cutoff"), L("Highest continuous frequency detected by Spek's 90th-percentile energy profile. 'Full band' confirms no lossy low-pass shelf below Nyquist.")))
                        )
                    }
                    .padding(.vertical, 6)
                } else if externalFailed {
                    Text(L("Couldn't decode audio stream for spectral analysis."))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ProgressView(value: max(0.05, externalProgress), total: 1.0)
                            .tint(palette.primary)
                        HStack {
                            Text(L("Analyzing spectrum & loudness (Spek)…"))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                            Spacer()
                            Text("\(Int((externalProgress * 100).rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                    }
                    .padding(.vertical, 8)
                }
            } header: {
                Text(L("Spectrogram"))
            }
            .toolSectionAppearance()

            // Section 2: Stereo, Silence & Signal Format Details
            if let r {
                Section {
                    analysisRow(
                        L("Spectral Cutoff"),
                        value: r.spectralCutoffText,
                        provenance: "Spek FFT",
                        info: (L("Spectral Cutoff"), L("Highest continuous frequency detected by Spek's 90th-percentile energy profile."))
                    )
                    analysisRow(
                        L("Nyquist"),
                        value: formatKhz(r.nyquistHz / 1000.0),
                        provenance: "File header",
                        info: (L("Nyquist Frequency"), L("Half of the sample rate (fs / 2)."))
                    )
                    analysisRow(
                        L("Decoded Format"),
                        value: r.decodedFormatText,
                        provenance: "Decoder"
                    )
                    analysisRow(
                        L("Samples"),
                        value: Self.numberFormatter.string(from: NSNumber(value: r.totalSamples)) ?? "\(r.totalSamples)",
                        provenance: "PCM stream"
                    )
                    if let corr = r.stereoCorrelation {
                        analysisRow(
                            L("Stereo"),
                            value: String(format: "Correlation %.2f", corr),
                            provenance: "L/R phase",
                            info: (L("Stereo Correlation"), L("Phase similarity between Left and Right channels (+1.0 = identical mono, 0.0 = wide stereo, negative = out-of-phase cancellation)."))
                        )
                    }
                    if let balance = r.balanceText {
                        analysisRow(
                            L("Balance"),
                            value: balance,
                            provenance: "L/R RMS"
                        )
                    }
                    if let sideMid = r.sideMidDb {
                        analysisRow(
                            L("Side/Mid"),
                            value: String(format: "%.1f dB", sideMid),
                            provenance: "Stereo width",
                            info: (L("Side/Mid Ratio"), L("Relative energy between the stereo difference (Side = L−R) and center sum (Mid = L+R)."))
                        )
                    }
                    analysisRow(
                        L("Leading Silence"),
                        value: String(format: "%.2f s", r.leadingSilenceSeconds),
                        provenance: "−60 dBFS gate"
                    )
                    analysisRow(
                        L("Trailing Silence"),
                        value: String(format: "%.2f s", r.trailingSilenceSeconds),
                        provenance: "−60 dBFS gate"
                    )
                    analysisRow(
                        L("Internal Gaps"),
                        value: r.internalGapsText,
                        provenance: "−60 dBFS gate"
                    )
                } header: {
                    Text(L("Signal & Stereo"))
                }
                .toolSectionAppearance()

                // Section 3: Dynamics, Peak, True Peak & DR Meter
                Section {
                    analysisRow(
                        L("Peak"),
                        value: String(format: "%.2f dBFS (at %@)", r.peakDbfs, formatTimestampTenths(r.peakTimeSeconds)),
                        provenance: "Sample peak",
                        info: (L("Sample Peak"), L("Maximum absolute digital PCM sample level relative to 0 dBFS full scale, and the exact timestamp where it occurs."))
                    )
                    analysisRow(
                        L("True Peak"),
                        value: String(format: "%.2f dBTP (at %@)", r.truePeakDbtp, formatTimestampTenths(r.truePeakTimeSeconds)),
                        provenance: "4x oversampled",
                        info: (L("True Peak (4x Oversampled)"), L("Inter-sample analog waveform peak reconstructed via 4x cubic interpolation. Values above 0.0 dBTP can clip in D/A converters."))
                    )
                    analysisRow(
                        L("DC Offset"),
                        value: String(format: "%+.4f%%", r.dcOffsetPercent),
                        provenance: "Mean amplitude",
                        info: (L("DC Offset"), L("Mean zero-frequency displacement of the waveform."))
                    )
                    analysisRow(
                        "RMS",
                        value: String(format: "%.1f dBFS", r.rmsDbfs),
                        provenance: "Full track",
                        info: ("RMS Level", L("Root-Mean-Square average signal power across the entire track in dBFS."))
                    )
                    analysisRow(
                        L("Dynamic Range"),
                        value: "DR\(r.dynamicRangeDR)",
                        provenance: "DR Meter",
                        info: (L("Dynamic Range (DR Meter)"), L("Official Pleasurize Music DR score computed from the difference between peak level and the top 20% loudest 3-second RMS blocks."))
                    )
                    ForEach(r.perChannel, id: \.label) { ch in
                        analysisRow(
                            "\(L("Channel")) \(ch.label)",
                            value: String(format: "Peak %.1f · RMS %.1f dBFS", ch.peakDbfs, ch.rmsDbfs),
                            provenance: String(format: "Crest %.1f dB · DR%d", ch.crestDb, ch.drValue)
                        )
                    }
                    analysisRow(
                        L("Clipping"),
                        value: r.clippedSamplesCount == 0 ? L("None") : "\(r.clippedSamplesCount) samples",
                        provenance: "Full-scale runs",
                        info: (L("Digital Clipping"), L("Counts runs of 3 or more consecutive samples hitting 0 dBFS full scale (≥ 99.99%)."))
                    )
                } header: {
                    Text(L("Dynamics & Peaks"))
                }
                .toolSectionAppearance()

                // Section 4: ITU-R BS.1770-4 / EBU R128 Loudness
                Section {
                    analysisRow(
                        L("Loudness"),
                        value: String(format: "%.1f LUFS", r.integratedLufs),
                        provenance: "ITU-R BS.1770-4",
                        info: (L("Integrated Loudness (EBU R128)"), L("ITU-R BS.1770-4 K-weighted integrated loudness with absolute (-70 LUFS) and relative (-10 LU) gating."))
                    )
                    analysisRow(
                        L("Range"),
                        value: String(format: "%.1f LU", r.loudnessRangeLu),
                        provenance: "EBU Tech 3342",
                        info: (L("Loudness Range (LRA)"), L("Statistical spread (10th to 95th percentile) of 3-second short-term loudness across the track."))
                    )
                    analysisRow(
                        "PLR",
                        value: String(format: "%.1f dB", r.plrDb),
                        provenance: "True Peak − LUFS",
                        info: ("Peak-to-Loudness Ratio (PLR)", L("Difference between True Peak (dBTP) and Integrated Loudness (LUFS)."))
                    )
                    analysisRow(
                        L("Max Momentary"),
                        value: String(format: "%.1f LUFS (at %@)", r.maxMomentaryLufs, formatTimestampTenths(r.maxMomentaryTimeSeconds)),
                        provenance: "400 ms window"
                    )
                    analysisRow(
                        L("Max Short-Term"),
                        value: String(format: "%.1f LUFS (at %@)", r.maxShortTermLufs, formatTimestampTenths(r.maxShortTermTimeSeconds)),
                        provenance: "3.0 s window"
                    )
                    analysisRow(
                        L("Suggested Track Gain"),
                        value: String(format: "%+.2f dB", r.suggestedTrackGainDb),
                        provenance: "−18 LUFS target",
                        info: (L("Suggested ReplayGain"), L("Gain adjustment needed to reach the ReplayGain 2.0 reference loudness target of -18.0 LUFS."))
                    )
                    analysisRow(
                        L("Headroom"),
                        value: String(format: "%+.2f dB", r.headroomDb),
                        provenance: "To 0.0 dBTP"
                    )
                    analysisRow(
                        L("After Suggested Gain"),
                        value: String(format: "%.2f dBTP", r.afterSuggestedGainDbtp),
                        provenance: "True Peak + Gain"
                    )
                } header: {
                    Text(L("Loudness (EBU R128)"))
                }
                .toolSectionAppearance()
            }
        }
        .alert(item: $activeTooltip) { tip in
            Alert(
                title: Text(tip.title),
                message: Text(tip.description),
                dismissButton: .default(Text(L("OK")))
            )
        }
    }

    // MARK: - Themed Row & Grid Helpers (Matching IMG_1994.PNG)

    private func pillButton(title: String, selected: Bool, compact: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 11.5 : 13, weight: selected ? .bold : .medium))
                .foregroundStyle(selected ? palette.onFilledButton : palette.onSurface)
                .padding(.horizontal, compact ? 10 : 14)
                .padding(.vertical, compact ? 5 : 6)
                .background(
                    Capsule()
                        .fill(selected ? palette.filledButton : palette.surfaceVariant.opacity(0.65))
                        .overlay(
                            Capsule().strokeBorder(
                                selected ? palette.primary : palette.outline.opacity(0.35),
                                lineWidth: 1
                            )
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private func analysisRow(
        _ label: String,
        value: String,
        provenance: String? = nil,
        info: (String, String)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                if let info {
                    Button {
                        activeTooltip = MetricTooltip(title: info.0, description: info.1)
                    } label: {
                        HStack(spacing: 4) {
                            Text(label).foregroundStyle(palette.onSurfaceVariant)
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant.opacity(0.75))
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(label).foregroundStyle(palette.onSurfaceVariant)
                }
                Spacer(minLength: Spacing.md)
                Text(value)
                    .foregroundStyle(palette.onSurface)
                    .multilineTextAlignment(.trailing)
            }
            .font(.subheadline)
            if let provenance {
                Text(provenance)
                    .font(.caption2)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func threeColumnGrid(
        col1: (label: String, value: String, info: (String, String)?),
        col2: (label: String, value: String, info: (String, String)?),
        col3: (label: String, value: String, info: (String, String)?)
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            gridCell(col1)
            gridCell(col2)
            gridCell(col3)
        }
    }

    @ViewBuilder
    private func gridCell(_ col: (label: String, value: String, info: (String, String)?)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if !col.label.isEmpty {
                if let info = col.info {
                    Button {
                        activeTooltip = MetricTooltip(title: info.0, description: info.1)
                    } label: {
                        HStack(spacing: 3) {
                            Text(col.label)
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                                .lineLimit(1)
                            Image(systemName: "info.circle")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.onSurfaceVariant.opacity(0.75))
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(col.label)
                        .font(.caption)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                Text(col.value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.onSurface)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Spectrogram Plot View

    @ViewBuilder
    private func spectrogramPlot(_ r: AudioAnalysisResult) -> some View {
        let plotHeight: CGFloat = 210
        let freqLabels: [(label: String, fractionFromTop: CGFloat)] = frequencyTicks(for: r, scale: scaleMode)
        let timeTicks: [(label: String, fraction: CGFloat)] = timeAxisTicks(duration: r.durationSeconds)
        let isCurrentPlayingSong = player?.currentSongID == song.id

        HStack(alignment: .top, spacing: 6) {
            // Left Frequency Axis Labels
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    ForEach(Array(freqLabels.enumerated()), id: \.offset) { _, tick in
                        Text(tick.label)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .position(
                                x: geo.size.width - 14,
                                y: min(max(6, tick.fractionFromTop * plotHeight), plotHeight - 6)
                            )
                    }
                }
            }
            .frame(width: 30, height: plotHeight)

            // Center Spectrogram Image + Grid Lines + Playhead + Tap-to-Seek
            VStack(spacing: 4) {
                GeometryReader { geo in
                    ZStack {
                        Color.black
                        if let image = SpekAudioAnalysisStore.shared.cachedImage(for: r, channel: channelMode, scale: scaleMode) {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.medium)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }

                        // Subtle horizontal frequency grid lines
                        ForEach(Array(freqLabels.enumerated()), id: \.offset) { _, tick in
                            Path { path in
                                let y = tick.fractionFromTop * geo.size.height
                                path.move(to: CGPoint(x: 0, y: y))
                                path.addLine(to: CGPoint(x: geo.size.width, y: y))
                            }
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                        }

                        // Subtle vertical time grid lines
                        ForEach(Array(timeTicks.enumerated()), id: \.offset) { _, tick in
                            Path { path in
                                let x = tick.fraction * geo.size.width
                                path.move(to: CGPoint(x: x, y: 0))
                                path.addLine(to: CGPoint(x: x, y: geo.size.height))
                            }
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                        }

                        // Isolated live playhead cursor line so playback clock ticks never invalidate the List Sections
                        if isCurrentPlayingSong, r.durationSeconds > 0 {
                            LiveSpectrogramPlayheadLine(
                                durationSeconds: r.durationSeconds,
                                width: geo.size.width,
                                height: geo.size.height
                            )
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(palette.outline.opacity(0.35), lineWidth: 0.8)
                    )
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onEnded { value in
                                guard isCurrentPlayingSong, let player, geo.size.width > 0 else { return }
                                let fraction = (value.location.x / geo.size.width).clamped(0, 1)
                                let targetMs = Int64((Double(fraction) * r.durationSeconds * 1000.0).rounded())
                                player.seek(to: targetMs)
                            }
                    )
                }
                .frame(height: plotHeight)

                // Time Axis + Playhead Triangle Marker
                GeometryReader { geo in
                    ZStack(alignment: .topLeading) {
                        if isCurrentPlayingSong, r.durationSeconds > 0 {
                            LiveSpectrogramPlayheadMarker(
                                durationSeconds: r.durationSeconds,
                                width: geo.size.width,
                                color: palette.onSurface
                            )
                        }
                        ForEach(Array(timeTicks.enumerated()), id: \.offset) { _, tick in
                            Text(tick.label)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(palette.onSurfaceVariant)
                                .position(
                                    x: min(max(14, tick.fraction * geo.size.width), geo.size.width - 14),
                                    y: 12
                                )
                        }
                    }
                }
                .frame(height: 20)
            }

            // Right Thermal Scale Bar (0 dB -> -60 dB -> -120 dB)
            HStack(alignment: .top, spacing: 4) {
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 1.00, green: 0.99, blue: 0.88), location: 0.00),
                        .init(color: Color(red: 1.00, green: 0.86, blue: 0.16), location: 0.18),
                        .init(color: Color(red: 0.98, green: 0.57, blue: 0.08), location: 0.35),
                        .init(color: Color(red: 0.88, green: 0.29, blue: 0.18), location: 0.50),
                        .init(color: Color(red: 0.65, green: 0.11, blue: 0.43), location: 0.65),
                        .init(color: Color(red: 0.29, green: 0.05, blue: 0.45), location: 0.80),
                        .init(color: Color(red: 0.08, green: 0.02, blue: 0.19), location: 0.92),
                        .init(color: .black, location: 1.00),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: 9, height: plotHeight)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .strokeBorder(palette.outline.opacity(0.35), lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 0) {
                    Text("0")
                    Spacer()
                    Text("-60")
                    Spacer()
                    Text("-120")
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(palette.onSurfaceVariant)
                .frame(height: plotHeight)
            }
        }
    }

    // MARK: - Formatting

    private func formatKhz(_ khz: Double) -> String {
        if abs(khz.rounded() - khz) < 0.05 {
            return String(format: "%.0f kHz", khz)
        }
        return String(format: "%.1f kHz", khz)
    }

    private func formatDurationSeconds(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }

    private func formatTimestampTenths(_ seconds: Double) -> String {
        let clamped = max(0.0, seconds)
        let mins = Int(clamped) / 60
        let rem = clamped - Double(mins * 60)
        return String(format: "%d:%04.1f", mins, rem)
    }

    private func frequencyTicks(for r: AudioAnalysisResult, scale: SpectrogramFrequencyScale) -> [(label: String, fractionFromTop: CGFloat)] {
        let nyquist = max(1000.0, r.nyquistHz)
        switch scale {
        case .logarithmic:
            let minFreq = 20.0
            let maxFreq = max(minFreq * 2, min(nyquist, 22_050.0))
            let logRatio = log(maxFreq / minFreq)
            let candidates: [(Double, String)] = [
                (20_000, "20k"),
                (10_000, "10k"),
                (5_000, "5k"),
                (2_000, "2k"),
                (1_000, "1k"),
                (500, "500"),
                (200, "200"),
                (100, "100"),
                (50, "50"),
            ]
            return candidates.compactMap { freq, label in
                guard freq <= maxFreq * 1.02, freq >= minFreq else { return nil }
                let norm = log(min(freq, maxFreq) / minFreq) / logRatio
                return (label, CGFloat(1.0 - norm))
            }
        case .linearSpek:
            let stepHz: Double = nyquist > 30_000 ? 10_000 : (nyquist > 16_000 ? 4_000 : 2_000)
            var ticks: [(String, CGFloat)] = []
            var freq = stepHz
            while freq < nyquist * 0.96 {
                let khz = Int((freq / 1000.0).rounded())
                let fracFromTop = CGFloat(1.0 - freq / nyquist)
                ticks.append(("\(khz)k", fracFromTop))
                freq += stepHz
            }
            let topKhz = String(format: "%.0fk", nyquist / 1000.0)
            ticks.insert((topKhz, 0.04), at: 0)
            return ticks
        }
    }

    private func timeAxisTicks(duration: Double) -> [(label: String, fraction: CGFloat)] {
        guard duration > 1 else { return [("0:00", 0)] }
        let step: Double
        if duration <= 90 { step = 20 }
        else if duration <= 360 { step = 60 }
        else if duration <= 900 { step = 120 }
        else { step = 300 }

        var out: [(String, CGFloat)] = [("0:00", 0.0)]
        var t = step
        while t < duration * 0.94 {
            out.append((formatDurationSeconds(t), CGFloat(t / duration)))
            t += step
        }
        return out
    }
}

/// Isolated child view that observes `player.clock.positionMs` so playback progress ticks
/// only redraw the 1.3pt playhead line instead of re-evaluating the entire `AudioAnalysisSections` List.
private struct LiveSpectrogramPlayheadLine: View {
    let durationSeconds: Double
    let width: CGFloat
    let height: CGFloat
    @Environment(PlayerController.self) private var player: PlayerController?

    var body: some View {
        let posSec = Double(player?.clock.positionMs ?? 0) / 1000.0
        let fraction = CGFloat((posSec / max(durationSeconds, 0.001)).clamped(0, 1))
        let x = fraction * width
        Path { path in
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: height))
        }
        .stroke(Color.white.opacity(0.9), lineWidth: 1.3)
        .allowsHitTesting(false)
    }
}

/// Isolated child view that observes `player.clock.positionMs` for the bottom time-axis triangle marker.
private struct LiveSpectrogramPlayheadMarker: View {
    let durationSeconds: Double
    let width: CGFloat
    let color: Color
    @Environment(PlayerController.self) private var player: PlayerController?

    var body: some View {
        let posSec = Double(player?.clock.positionMs ?? 0) / 1000.0
        let fraction = CGFloat((posSec / max(durationSeconds, 0.001)).clamped(0, 1))
        Image(systemName: "arrowtriangle.up.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(color)
            .position(x: fraction * width, y: 3)
            .allowsHitTesting(false)
    }
}

