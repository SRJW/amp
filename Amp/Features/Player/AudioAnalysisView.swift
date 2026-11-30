import SwiftUI
import UIKit

/// Poweramp + Spek style Audio Analysis card view:
/// Displays format & Nyquist/Spectral Cutoff integrity, stereo correlation/balance/side-mid,
/// leading/trailing silence & internal gaps, interactive All/L/R + Log/Linear(Spek) thermal
/// spectrogram (-120 to 0 dBFS), band energy, Peak/True Peak/DC Offset/RMS/DR, and ITU-R BS.1770-4 Loudness.
struct AudioAnalysisContentView: View {
    let song: Song
    @Environment(PlayerController.self) private var player: PlayerController?
    @Environment(\.palette) private var palette
    @State private var result: AudioAnalysisResult?
    @State private var progress: Double = 0
    @State private var isFailed = false
    @State private var channelMode: SpectrogramChannelMode = .all
    @State private var scaleMode: SpectrogramFrequencyScale = .logarithmic
    @State private var spectrogramImage: UIImage?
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Top Header: Icon + "Audio Analysis" + file path
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.35, green: 0.62, blue: 0.96))
                            .frame(width: 26, height: 26)
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(red: 0.06, green: 0.09, blue: 0.14))
                    }
                    Text(L("Audio Analysis"))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                Text(song.path)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .textSelection(.enabled)
            }

            analysisDivider

            if let r = result {
                loadedContent(r)
            } else if isFailed {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(Color.white.opacity(0.6))
                    Text(L("Couldn't decode audio stream for spectral analysis."))
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                VStack(spacing: 12) {
                    ProgressView(value: max(0.05, progress), total: 1.0)
                        .tint(Color(red: 0.96, green: 0.62, blue: 0.18))
                    HStack {
                        Text(L("Analyzing spectrum & loudness (Spek vDSP)…"))
                            .font(.caption)
                            .foregroundStyle(Color.white.opacity(0.7))
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.7))
                    }
                }
                .padding(.vertical, 28)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(red: 0.075, green: 0.10, blue: 0.135))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                )
        )
        .task(id: song.id) {
            await runAnalysis()
        }
        .onChange(of: channelMode) { _, _ in
            regenerateBitmap()
        }
        .onChange(of: scaleMode) { _, _ in
            regenerateBitmap()
        }
        .alert(item: $activeTooltip) { tip in
            Alert(
                title: Text(tip.title),
                message: Text(tip.description),
                dismissButton: .default(Text(L("OK")))
            )
        }
    }

    @ViewBuilder
    private func loadedContent(_ r: AudioAnalysisResult) -> some View {
        // Section 1: Codec & Format Grid
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                metricLabel(L("Codec"))
                HStack(spacing: 6) {
                    Text(r.isLossless ? "LOSSLESS" : "LOSSY")
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(r.isLossless ? Color(red: 0.42, green: 0.75, blue: 1.0) : Color.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            (r.isLossless ? Color(red: 0.42, green: 0.75, blue: 1.0) : Color.orange).opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                        )
                    Text(r.codecSummary)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }

            threeColumnRow(
                col1: (L("Sample Rate"), formatKhz(Double(r.sampleRateHz) / 1000.0), nil),
                col2: (L("Nyquist"), formatKhz(r.nyquistHz / 1000.0), (L("Nyquist Frequency"), L("Half of the sample rate (fs / 2). The highest frequency that can be represented without aliasing."))),
                col3: (L("Spectral Cutoff"), r.spectralCutoffText, (L("Spectral Cutoff"), L("Highest continuous frequency detected by Spek's 90th-percentile energy profile. 'Full band' confirms no lossy low-pass shelf below Nyquist.")))
            )

            if r.isSuspectedTranscode {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(L("Lossless container has a hard spectral shelf at %@ (possible lossy transcode).", r.spectralCutoffText))
                        .font(.caption)
                        .foregroundStyle(Color.orange.opacity(0.95))
                }
                .padding(8)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            threeColumnRow(
                col1: (L("Bit Depth"), r.bitDepthText, nil),
                col2: (L("Decoded Format"), r.decodedFormatText, nil),
                col3: (L("Bitrate"), r.bitrateKbps > 0 ? "\(r.bitrateKbps) kbps" : "—", nil)
            )

            threeColumnRow(
                col1: (L("Channels"), r.channelsText, nil),
                col2: (
                    L("Stereo"),
                    r.stereoCorrelation.map { String(format: "Correlation %.2f", $0) } ?? "Mono",
                    (L("Stereo Correlation"), L("Phase similarity between Left and Right channels (+1.0 = identical mono, 0.0 = wide uncorrelated stereo, negative = out-of-phase cancellation)."))
                ),
                col3: ("", "", nil)
            )

            if r.channelCount > 1 {
                threeColumnRow(
                    col1: (L("Balance"), r.balanceText ?? "Center 0.00 dB", nil),
                    col2: (
                        L("Side/Mid"),
                        r.sideMidDb.map { String(format: "%.1f dB", $0) } ?? "—",
                        (L("Side/Mid Ratio"), L("Relative energy between the stereo difference (Side = L−R) and center sum (Mid = L+R)."))
                    ),
                    col3: ("", "", nil)
                )
            }

            threeColumnRow(
                col1: (L("Duration"), formatDurationSeconds(r.durationSeconds), nil),
                col2: (L("Size"), String(format: "%.2f MB", Double(r.fileSizeBytes) / (1024.0 * 1024.0)), nil),
                col3: (L("Samples"), Self.numberFormatter.string(from: NSNumber(value: r.totalSamples)) ?? "\(r.totalSamples)", nil)
            )
        }

        analysisDivider

        // Section 2: Leading / Trailing Silence & Internal Gaps
        VStack(alignment: .leading, spacing: 14) {
            threeColumnRow(
                col1: (L("Leading Silence"), String(format: "%.2f s", r.leadingSilenceSeconds), nil),
                col2: (L("Trailing Silence"), String(format: "%.2f s", r.trailingSilenceSeconds), nil),
                col3: ("", "", nil)
            )
            VStack(alignment: .leading, spacing: 3) {
                metricLabel(L("Internal Gaps"))
                metricValue(r.internalGapsText)
            }
        }

        analysisDivider

        // Section 3: Spek Spectrogram + Controls + Band Energy
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Spectrogram"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.65))
                Spacer()
                // Scale Toggle: Log vs Linear (Spek)
                HStack(spacing: 4) {
                    ForEach(SpectrogramFrequencyScale.allCases) { mode in
                        Button {
                            scaleMode = mode
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 11, weight: scaleMode == mode ? .bold : .medium))
                                .foregroundStyle(scaleMode == mode ? .white : Color.white.opacity(0.58))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(scaleMode == mode ? Color.white.opacity(0.16) : Color.clear)
                                        .overlay(
                                            Capsule().strokeBorder(Color.white.opacity(scaleMode == mode ? 0.36 : 0.14), lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Channel Selector Pills: All | L | R
            HStack(spacing: 8) {
                ForEach(SpectrogramChannelMode.allCases) { mode in
                    if mode == .all || r.channelCount > 1 {
                        Button {
                            channelMode = mode
                        } label: {
                            Text(mode.rawValue)
                                .font(.system(size: 13, weight: channelMode == mode ? .bold : .medium))
                                .foregroundStyle(channelMode == mode ? .white : Color.white.opacity(0.58))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(channelMode == mode ? Color(red: 0.18, green: 0.25, blue: 0.36) : Color.clear)
                                        .overlay(
                                            Capsule().strokeBorder(
                                                channelMode == mode ? Color(red: 0.48, green: 0.68, blue: 0.98) : Color.white.opacity(0.18),
                                                lineWidth: 1
                                            )
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
            }

            // Spectrogram Plot + Frequency Axis + Time Axis + Thermal Colorbar
            spectrogramPlot(r)

            // Band Energy Summary: Bass, Mid, Treble, Subsonic
            threeColumnRow(
                col1: (L("Bass"), String(format: "%.1f dB", r.bassDb), (L("Bass (20–250 Hz)"), L("Integrated spectral power in the low-frequency fundamental and bass region."))),
                col2: (L("Mid"), String(format: "%.1f dB", r.midDb), (L("Mid (250 Hz–4 kHz)"), L("Integrated spectral power across vocals and core musical instruments."))),
                col3: (L("Treble"), String(format: "%.1f dB", r.trebleDb), (L("Treble (4–20 kHz)"), L("Integrated spectral power across high-frequency harmonics, air, and cymbals.")))
            )
            .padding(.top, 4)

            threeColumnRow(
                col1: (L("Subsonic"), String(format: "%.1f dB", r.subsonicDb), (L("Subsonic (< 20 Hz)"), L("Infra-bass energy below human hearing threshold (2–20 Hz)."))),
                col2: ("", "", nil),
                col3: ("", "", nil)
            )
        }

        analysisDivider

        // Section 4: Peak, True Peak, DC Offset, RMS, Dynamic Range, Per Channel
        VStack(alignment: .leading, spacing: 14) {
            threeColumnRow(
                col1: (
                    L("Peak"),
                    String(format: "%.2f dBFS\nat %@", r.peakDbfs, formatTimestampTenths(r.peakTimeSeconds)),
                    (L("Sample Peak"), L("Maximum absolute digital PCM sample level relative to 0 dBFS full scale, and the exact timestamp where it occurs."))
                ),
                col2: (
                    L("True Peak"),
                    String(format: "%.2f dBTP\nat %@", r.truePeakDbtp, formatTimestampTenths(r.truePeakTimeSeconds)),
                    (L("True Peak (4x Oversampled)"), L("Estimated inter-sample analog waveform peak reconstructed via 4x cubic interpolation. Values above 0.0 dBTP can clip in D/A converters."))
                ),
                col3: (
                    L("DC Offset"),
                    String(format: "%+.4f%%", r.dcOffsetPercent),
                    (L("DC Offset"), L("Mean zero-frequency displacement of the waveform. Ideal recordings have 0.0000% DC offset."))
                )
            )

            threeColumnRow(
                col1: (
                    "RMS",
                    String(format: "%.1f dBFS", r.rmsDbfs),
                    ("RMS Level", L("Root-Mean-Square average signal power across the entire track in dBFS."))
                ),
                col2: (
                    L("Dynamic Range"),
                    "DR\(r.dynamicRangeDR)",
                    (L("Dynamic Range (DR Meter)"), L("Official Pleasurize Music DR score computed from the difference between peak level and the top 20% loudest 3-second RMS blocks."))
                ),
                col3: ("", "", nil)
            )

            VStack(alignment: .leading, spacing: 4) {
                metricLabelWithInfo(L("Per Channel"), info: (L("Per Channel Dynamics"), L("Individual Left and Right channel sample peak, RMS level, Crest factor (Peak − RMS), and DR score.")))
                ForEach(r.perChannel, id: \.label) { ch in
                    Text(String(format: "%@: peak %.1f, RMS %.1f dBFS\ncrest %.1f dB, DR %d", ch.label, ch.peakDbfs, ch.rmsDbfs, ch.crestDb, ch.drValue))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineSpacing(2)
                }
            }
        }

        analysisDivider

        // Section 5: ITU-R BS.1770-4 / EBU R128 Loudness, Gain, Headroom & Clipping
        VStack(alignment: .leading, spacing: 14) {
            threeColumnRow(
                col1: (
                    L("Loudness"),
                    String(format: "%.1f LUFS", r.integratedLufs),
                    (L("Integrated Loudness (EBU R128)"), L("ITU-R BS.1770-4 K-weighted integrated loudness with absolute (-70 LUFS) and relative (-10 LU) gating."))
                ),
                col2: (
                    L("Range"),
                    String(format: "%.1f LU", r.loudnessRangeLu),
                    (L("Loudness Range (LRA)"), L("EBU Tech 3342 statistical spread (10th to 95th percentile) of 3-second short-term loudness across the track."))
                ),
                col3: (
                    "PLR",
                    String(format: "%.1f dB", r.plrDb),
                    ("Peak-to-Loudness Ratio (PLR)", L("Difference between True Peak (dBTP) and Integrated Loudness (LUFS). Higher PLR indicates more preserved transient punch."))
                )
            )

            threeColumnRow(
                col1: (
                    L("Max Momentary"),
                    String(format: "%.1f LUFS\nat %@", r.maxMomentaryLufs, formatTimestampTenths(r.maxMomentaryTimeSeconds)),
                    (L("Max Momentary Loudness"), L("Highest K-weighted loudness over a 400 ms sliding window."))
                ),
                col2: (
                    L("Max Short-Term"),
                    String(format: "%.1f LUFS\nat %@", r.maxShortTermLufs, formatTimestampTenths(r.maxShortTermTimeSeconds)),
                    (L("Max Short-Term Loudness"), L("Highest K-weighted loudness over a 3.0-second sliding window."))
                ),
                col3: ("", "", nil)
            )

            threeColumnRow(
                col1: (
                    L("Suggested Track Gain"),
                    String(format: "%+.2f dB", r.suggestedTrackGainDb),
                    (L("Suggested ReplayGain"), L("Gain adjustment needed to reach the ReplayGain 2.0 reference loudness target of -18.0 LUFS."))
                ),
                col2: (
                    L("Tag Track Gain"),
                    r.tagTrackGainDb.map { String(format: "%+.2f dB", $0) } ?? L("No tag"),
                    nil
                ),
                col3: ("", "", nil)
            )

            threeColumnRow(
                col1: (
                    L("Headroom"),
                    String(format: "%+.2f dB", r.headroomDb),
                    (L("True Peak Headroom"), L("Remaining margin below 0.0 dBTP before inter-sample clipping occurs."))
                ),
                col2: (
                    L("After Suggested Gain"),
                    String(format: "%.2f dBTP", r.afterSuggestedGainDbtp),
                    nil
                ),
                col3: (
                    L("After Tag Gain"),
                    r.afterTagGainDbtp.map { String(format: "%.2f dBTP", $0) } ?? L("No tag"),
                    nil
                )
            )

            VStack(alignment: .leading, spacing: 3) {
                metricLabelWithInfo(L("Clipping"), info: (L("Digital Clipping"), L("Counts runs of 3 or more consecutive samples hitting 0 dBFS full scale (≥ 99.99%).")))
                metricValue(r.clippedSamplesCount == 0 ? L("None") : "\(r.clippedSamplesCount) samples")
            }
        }
    }

    // MARK: - Spectrogram Plot View

    @ViewBuilder
    private func spectrogramPlot(_ r: AudioAnalysisResult) -> some View {
        let plotHeight: CGFloat = 206
        let freqLabels: [(label: String, fractionFromTop: CGFloat)] = frequencyTicks(for: r, scale: scaleMode)
        let timeTicks: [(label: String, fraction: CGFloat)] = timeAxisTicks(duration: r.durationSeconds)
        let isCurrentPlayingSong = player?.state.currentSong?.id == song.id
        let playheadFraction: CGFloat? = {
            guard isCurrentPlayingSong, let player, r.durationSeconds > 0 else { return nil }
            let posSec = Double(player.displayPositionMs()) / 1000.0
            return CGFloat((posSec / r.durationSeconds).clamped(0, 1))
        }()

        HStack(alignment: .top, spacing: 6) {
            // Left Frequency Axis Labels
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    ForEach(Array(freqLabels.enumerated()), id: \.offset) { _, tick in
                        Text(tick.label)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.65))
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
                        if let image = spectrogramImage {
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
                            .stroke(Color.white.opacity(0.11), lineWidth: 0.5)
                        }

                        // Subtle vertical time grid lines
                        ForEach(Array(timeTicks.enumerated()), id: \.offset) { _, tick in
                            Path { path in
                                let x = tick.fraction * geo.size.width
                                path.move(to: CGPoint(x: x, y: 0))
                                path.addLine(to: CGPoint(x: x, y: geo.size.height))
                            }
                            .stroke(Color.white.opacity(0.11), lineWidth: 0.5)
                        }

                        // Live playhead cursor line if this track is loaded in PlayerController
                        if let playheadFraction {
                            let x = playheadFraction * geo.size.width
                            Path { path in
                                path.move(to: CGPoint(x: x, y: 0))
                                path.addLine(to: CGPoint(x: x, y: geo.size.height))
                            }
                            .stroke(Color.white.opacity(0.85), lineWidth: 1.2)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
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
                        if let playheadFraction {
                            Image(systemName: "arrowtriangle.up.fill")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(.white)
                                .position(x: playheadFraction * geo.size.width, y: 3)
                        }
                        ForEach(Array(timeTicks.enumerated()), id: \.offset) { _, tick in
                            Text(tick.label)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.white.opacity(0.65))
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
                        .init(color: Color(red: 0.99, green: 0.86, blue: 0.22), location: 0.10),
                        .init(color: Color(red: 0.96, green: 0.52, blue: 0.06), location: 0.24),
                        .init(color: Color(red: 0.80, green: 0.20, blue: 0.19), location: 0.40),
                        .init(color: Color(red: 0.54, green: 0.08, blue: 0.45), location: 0.56),
                        .init(color: Color(red: 0.24, green: 0.05, blue: 0.44), location: 0.72),
                        .init(color: Color(red: 0.05, green: 0.03, blue: 0.18), location: 0.86),
                        .init(color: .black, location: 1.00),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: 9, height: plotHeight)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 0) {
                    Text("0")
                    Spacer()
                    Text("-60")
                    Spacer()
                    Text("-120")
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.65))
                .frame(height: plotHeight)
            }
        }
    }

    // MARK: - Formatting & Layout Components

    private var analysisDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(height: 1)
    }

    private func metricLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.56))
            .lineLimit(1)
    }

    @ViewBuilder
    private func metricLabelWithInfo(_ title: String, info: (String, String)?) -> some View {
        if let info {
            Button {
                activeTooltip = MetricTooltip(title: info.0, description: info.1)
            } label: {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.56))
                        .lineLimit(1)
                    Image(systemName: "info.circle")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.42))
                }
            }
            .buttonStyle(.plain)
        } else {
            metricLabel(title)
        }
    }

    private func metricValue(_ value: String) -> some View {
        Text(value)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func threeColumnRow(
        col1: (label: String, value: String, info: (String, String)?),
        col2: (label: String, value: String, info: (String, String)?),
        col3: (label: String, value: String, info: (String, String)?)
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            columnCell(col1)
            columnCell(col2)
            columnCell(col3)
        }
    }

    @ViewBuilder
    private func columnCell(_ col: (label: String, value: String, info: (String, String)?)) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if !col.label.isEmpty {
                metricLabelWithInfo(col.label, info: col.info)
                metricValue(col.value)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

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
            // Classic Spek linear kHz ticks from Nyquist down to 2 kHz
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

    private func runAnalysis() async {
        result = nil
        spectrogramImage = nil
        isFailed = false
        progress = 0.02

        let currentSong = song
        let computed = await SpekAudioAnalysisStore.shared.analyze(song: currentSong) { p in
            Task { @MainActor in
                self.progress = p
            }
        }
        guard !Task.isCancelled else { return }
        if let computed {
            result = computed
            regenerateBitmap()
        } else {
            isFailed = true
        }
    }

    private func regenerateBitmap() {
        guard let r = result else { return }
        let ch = channelMode
        let sc = scaleMode
        spectrogramImage = SpekAudioAnalyzer.renderSpectrogramImage(
            result: r,
            channel: ch,
            scale: sc,
            imageHeight: 256
        )
    }
}
