import AVFoundation
import SwiftUI

/// Studio-grade audio visualizer coupled to amp's native Liquid Glass UI and palette:
/// Spectrum (continuous logarithmic FFT + stereo L/R LUFS meters), Vectorscope (L/R diamond
/// goniometer + stereo correlation), Analog VU Meter (classic scale + orange needle), and
/// Waveform (studio oscilloscope). Reads only from [AudioTap] while on screen.
struct VisualizerView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.visualWorkBudget) private var budget
    @AppStorage(PlayerControlPreferences.buttonScaleKey) private var buttonScale = 1.0
    @AppStorage(PlayerControlPreferences.glassButtonsKey) private var glassButtons = false
    @State private var engine: VisualizerEngine?
    @State private var status: VisualizerStatus = .waiting
    @State private var holdsTap = false

    var body: some View {
        let song = player.state.currentSong
        let options = settings.visualizer
        let scale = PlayerControlPreferences.clamped(buttonScale)
        let sideSize = 50 * scale
        let playSize = 68 * scale

        VStack(spacing: Spacing.md) {
            // Top bar: circular glass Close · Title · circular glass Options
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                        .frame(width: 40, height: 40)
                        .glassSurface(cornerRadius: 20, enabled: settings.glassEnabled)
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel("Close visualizer")

                Spacer()
                Text(L("Visualizer"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(palette.onSurface)
                Spacer()

                optionsMenu(options)
            }
            .padding(.top, Spacing.xs)

            // Segmented Liquid Glass module selector
            moduleSelector(selection: Binding(
                get: { options.mode },
                set: { mode in settings.visualizer.mode = mode }
            ))

            // Main studio analyzer card
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.28) : palette.surface.opacity(0.65))
                    .glassSurface(cornerRadius: 26, enabled: settings.glassEnabled, interactive: false)

                if let engine {
                    TimelineView(.animation(minimumInterval: options.reduceMotion ? 1.0 / 20 : budget.visualizerInterval,
                                            paused: scenePhase != .active)) { context in
                        Canvas { canvas, size in
                            engine.update(now: context.date.timeIntervalSince1970, isPlaying: player.state.isPlaying)
                            draw(engine, mode: options.mode, in: &canvas, size: size)
                        }
                        .onChange(of: context.date) { _, _ in
                            if engine.status != status { status = engine.status }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .accessibilityLabel(description(options.mode))
                }

                statusMessage(song)
            }
            .frame(maxHeight: .infinity)

            if let song {
                VStack(spacing: 3) {
                    Text(song.title)
                        .font(.headline)
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.subheadline)
                        .foregroundStyle(palette.onSurfaceVariant)
                        .lineLimit(1)
                }
                .padding(.top, 2)
            }

            HStack(spacing: Spacing.xxl) {
                Button { player.skipPrevious() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22 * scale, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                        .frame(width: sideSize, height: sideSize)
                        .background {
                            if !glassButtons {
                                Circle().fill(palette.surfaceVariant.opacity(0.7))
                            }
                        }
                        .glassIf(glassButtons && settings.glassEnabled, in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel("Previous")

                Button { player.togglePlayPause() } label: {
                    Image(systemName: player.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 28 * scale, weight: .bold))
                        .foregroundStyle(glassButtons ? palette.onSurface : palette.onFilledButton)
                        .frame(width: playSize, height: playSize)
                        .background {
                            if !glassButtons {
                                Circle().fill(palette.filledButton)
                            }
                        }
                        .glassIf(glassButtons && settings.glassEnabled, in: Circle(), interactive: true)
                        .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
                        .contentShape(Circle())
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel(player.state.isPlaying ? "Pause" : "Play")

                Button { player.skipNext() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22 * scale, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                        .frame(width: sideSize, height: sideSize)
                        .background {
                            if !glassButtons {
                                Circle().fill(palette.surfaceVariant.opacity(0.7))
                            }
                        }
                        .glassIf(glassButtons && settings.glassEnabled, in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(FloatingControlPressStyle())
                .accessibilityLabel("Next")
            }
            .padding(.top, Spacing.xs)
            .padding(.bottom, Spacing.lg)
        }
        .padding(.horizontal, Spacing.lg)
        .background {
            ZStack {
                palette.background.ignoresSafeArea()
                RadialGradient(
                    colors: [palette.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), .clear],
                    center: .center,
                    startRadius: 20,
                    endRadius: 340
                )
                .ignoresSafeArea()
            }
        }
        .onAppear {
            let made = VisualizerEngine(tap: player.engine.tap)
            made.apply(settings.visualizer)
            made.outputLatency = player.engine.outputLatency
            engine = made
            setTapActive(scenePhase == .active)
        }
        .onDisappear {
            setTapActive(false)
            engine?.reset()
            engine = nil
        }
        .onChange(of: settings.visualizer) { _, new in engine?.apply(new) }
        .onChange(of: scenePhase) { _, phase in setTapActive(phase == .active && engine != nil) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            engine?.outputLatency = player.engine.outputLatency
        }
    }

    private func moduleSelector(selection: Binding<VisualizerMode>) -> some View {
        HStack(spacing: 2) {
            ForEach(VisualizerMode.allCases, id: \.self) { mode in
                let selected = selection.wrappedValue == mode
                Button {
                    withAnimation(settings.visualizer.reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                        selection.wrappedValue = mode
                    }
                } label: {
                    Text(L(mode.label))
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.onFilledButton : palette.onSurface.opacity(0.78))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 2)
                        .background {
                            if selected {
                                Capsule().fill(palette.filledButton)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassSurface(cornerRadius: 999, enabled: settings.glassEnabled)
    }

    private func setTapActive(_ active: Bool) {
        guard active != holdsTap else { return }
        holdsTap = active
        if active { player.engine.tap.acquire() }
        else { player.engine.tap.release() }
    }

    private func optionsMenu(_ options: VisualizerSettings) -> some View {
        Menu {
            Picker("Sensitivity", selection: Binding(get: { options.sensitivity }, set: { settings.visualizer.sensitivity = $0 })) {
                Text("Low").tag(VisualizerSensitivity.low)
                Text("Normal").tag(VisualizerSensitivity.normal)
                Text("High").tag(VisualizerSensitivity.high)
            }
            Picker("Smoothing", selection: Binding(get: { options.smoothing }, set: { settings.visualizer.smoothing = $0 })) {
                Text("Responsive").tag(VisualizerSmoothing.responsive)
                Text("Balanced").tag(VisualizerSmoothing.balanced)
                Text("Smooth").tag(VisualizerSmoothing.smooth)
            }
            Toggle("Reduce motion", isOn: Binding(get: { options.reduceMotion }, set: { settings.visualizer.reduceMotion = $0 }))
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(palette.onSurface)
                .frame(width: 40, height: 40)
                .glassSurface(cornerRadius: 20, enabled: settings.glassEnabled)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Visualizer options")
    }

    @ViewBuilder
    private func statusMessage(_ song: Song?) -> some View {
        let text: String? = song == nil ? "Play something to see it here."
            : status == .unavailable ? "The visualizer cannot read this audio. Playback is not affected."
            : status == .waiting ? "Listening…"
            : status == .paused ? "Paused" : nil
        if let text {
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm)
                .glassSurface(cornerRadius: 16, enabled: settings.glassEnabled, interactive: false)
        }
    }

    private func description(_ mode: VisualizerMode) -> String {
        switch mode {
        case .spectrumBars: "Spectrum of the music playing"
        case .vectorscope: "Stereo vectorscope of the music playing"
        case .vuMeter: "Analog VU meter of the music playing"
        case .oscilloscope: "Waveform of the music playing"
        case .particles: "Polar stereo particle meter of the music playing"
        }
    }

    // MARK: - Studio Canvas Drawing

    private func draw(_ engine: VisualizerEngine, mode: VisualizerMode, in context: inout GraphicsContext, size: CGSize) {
        let accent = palette.primary
        let ink = palette.onSurface
        let gridColor = ink.opacity(colorScheme == .dark ? 0.08 : 0.07)
        let labelColor = ink.opacity(0.48)

        drawStudioGrid(in: &context, rect: CGRect(origin: .zero, size: size), color: gridColor)

        switch mode {
        case .spectrumBars:
            drawSpectrumAndLufs(engine, in: &context, size: size, accent: accent, ink: ink, labelColor: labelColor)
        case .vectorscope:
            drawVectorscope(engine, in: &context, size: size, accent: accent, ink: ink, labelColor: labelColor)
        case .vuMeter:
            drawVUMeter(engine, in: &context, size: size, accent: accent, ink: ink, labelColor: labelColor)
        case .oscilloscope:
            drawWaveform(engine, in: &context, size: size, accent: accent, ink: ink, labelColor: labelColor)
        case .particles:
            drawParticles(engine, in: &context, size: size, accent: accent, ink: ink)
        }
    }

    private func drawStudioGrid(in context: inout GraphicsContext, rect: CGRect, color: Color) {
        let step: CGFloat = 24
        var grid = Path()
        var x = rect.minX + step
        while x < rect.maxX {
            grid.move(to: CGPoint(x: x, y: rect.minY))
            grid.addLine(to: CGPoint(x: x, y: rect.maxY))
            x += step
        }
        var y = rect.minY + step
        while y < rect.maxY {
            grid.move(to: CGPoint(x: rect.minX, y: y))
            grid.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += step
        }
        context.stroke(grid, with: .color(color), lineWidth: 0.75)
    }

    private func drawSpectrumAndLufs(
        _ engine: VisualizerEngine,
        in context: inout GraphicsContext,
        size: CGSize,
        accent: Color,
        ink: Color,
        labelColor: Color
    ) {
        let sideMeterWidth: CGFloat = 38
        let plot = CGRect(
            x: sideMeterWidth,
            y: 26,
            width: max(size.width - sideMeterWidth * 2, 40),
            height: max(size.height - 62, 40)
        )

        // Left & Right slim studio level meters flanking the FFT plot
        let leftBarRect = CGRect(x: 13, y: plot.minY, width: 10, height: plot.height)
        let rightBarRect = CGRect(x: size.width - 23, y: plot.minY, width: 10, height: plot.height)
        drawLevelMeter(in: &context, rect: leftBarRect, levelDb: engine.leftLevelDb, peakDb: engine.leftPeakHoldDb, accent: accent, ink: ink)
        drawLevelMeter(in: &context, rect: rightBarRect, levelDb: engine.rightLevelDb, peakDb: engine.rightPeakHoldDb, accent: accent, ink: ink)

        // Smooth continuous logarithmic FFT curve
        let levels = engine.spectrum
        if levels.count >= 2 {
            let points: [CGPoint] = levels.enumerated().map { idx, level in
                let x = plot.minX + CGFloat(idx) / CGFloat(levels.count - 1) * plot.width
                let y = plot.maxY - CGFloat(level).clamped(0, 1) * plot.height
                return CGPoint(x: x, y: y)
            }
            var curve = Path()
            curve.move(to: points[0])
            for i in 1..<points.count {
                let prev = points[i - 1]
                let curr = points[i]
                let mid = CGPoint(x: (prev.x + curr.x) / 2, y: (prev.y + curr.y) / 2)
                curve.addQuadCurve(to: mid, control: prev)
                if i == points.count - 1 {
                    curve.addLine(to: curr)
                }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            fill.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
            fill.closeSubpath()

            context.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [accent.opacity(0.32), accent.opacity(0.03)]),
                    startPoint: CGPoint(x: plot.midX, y: plot.minY),
                    endPoint: CGPoint(x: plot.midX, y: plot.maxY)
                )
            )
            context.stroke(curve, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            context.stroke(curve, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }

        // Frequency markers along the bottom
        let labels: [(String, CGFloat)] = [("100Hz", 0.16), ("1kHz", 0.50), ("10kHz", 0.86)]
        for (text, frac) in labels {
            let x = plot.minX + plot.width * frac
            context.draw(
                Text(text).font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundColor(labelColor),
                at: CGPoint(x: x, y: plot.maxY + 14)
            )
        }

        drawLufsBadge(engine.momentaryLufs, in: &context, at: CGPoint(x: size.width / 2, y: 16), ink: ink)
    }

    private func drawLevelMeter(
        in context: inout GraphicsContext,
        rect: CGRect,
        levelDb: Float,
        peakDb: Float,
        accent: Color,
        ink: Color
    ) {
        context.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .color(ink.opacity(0.10)))
        let norm = CGFloat(((levelDb + 60) / 60).clamped(0, 1))
        let fillHeight = rect.height * norm
        if fillHeight > 1 {
            let fillRect = CGRect(x: rect.minX, y: rect.maxY - fillHeight, width: rect.width, height: fillHeight)
            context.fill(Path(roundedRect: fillRect, cornerRadius: rect.width / 2), with: .color(accent))
        }
        let peakNorm = CGFloat(((peakDb + 60) / 60).clamped(0, 1))
        if peakNorm > 0.02 {
            let py = rect.maxY - rect.height * peakNorm
            let tick = CGRect(x: rect.minX - 1, y: py - 1, width: rect.width + 2, height: 2)
            context.fill(Path(roundedRect: tick, cornerRadius: 1), with: .color(ink.opacity(0.85)))
        }
    }

    private func drawVectorscope(
        _ engine: VisualizerEngine,
        in context: inout GraphicsContext,
        size: CGSize,
        accent: Color,
        ink: Color,
        labelColor: Color
    ) {
        let center = CGPoint(x: size.width / 2, y: size.height * 0.45)
        let radius = min(size.width * 0.38, size.height * 0.35)
        let scopeScale = radius * 0.94

        // Diamond frame
        var diamond = Path()
        diamond.move(to: CGPoint(x: center.x, y: center.y - radius))
        diamond.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        diamond.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        diamond.addLine(to: CGPoint(x: center.x - radius, y: center.y))
        diamond.closeSubpath()
        context.stroke(diamond, with: .color(ink.opacity(0.26)), lineWidth: 1.1)

        // Mid/Side crosshairs + 45-degree L/R diagonal guides
        var guides = Path()
        guides.move(to: CGPoint(x: center.x - radius, y: center.y))
        guides.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        guides.move(to: CGPoint(x: center.x, y: center.y - radius))
        guides.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        let half = radius * 0.5
        guides.move(to: CGPoint(x: center.x - half, y: center.y - half))
        guides.addLine(to: CGPoint(x: center.x + half, y: center.y + half))
        guides.move(to: CGPoint(x: center.x + half, y: center.y - half))
        guides.addLine(to: CGPoint(x: center.x - half, y: center.y + half))
        context.stroke(guides, with: .color(ink.opacity(0.13)), lineWidth: 0.8)

        // Axis labels (L upper-left, R upper-right, +1/-1 vertical M axis)
        context.draw(Text("L").font(.system(size: 11, weight: .bold)).foregroundColor(labelColor), at: CGPoint(x: center.x - half - 11, y: center.y - half - 11))
        context.draw(Text("R").font(.system(size: 11, weight: .bold)).foregroundColor(labelColor), at: CGPoint(x: center.x + half + 11, y: center.y - half - 11))
        context.draw(Text("+1").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(labelColor), at: CGPoint(x: center.x, y: center.y - radius - 11))
        context.draw(Text("-1").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(labelColor), at: CGPoint(x: center.x, y: center.y + radius + 11))

        func tracePath(for points: [CGPoint]) -> Path {
            var path = Path()
            for (idx, pt) in points.enumerated() {
                let p = CGPoint(x: center.x + pt.x * scopeScale, y: center.y - pt.y * scopeScale)
                if idx == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            return path
        }

        // Phosphor persistence layers (oldest -> newest) + bright live core inside the diamond
        context.drawLayer { layer in
            layer.clip(to: diamond)
            let history = engine.vectorscopeHistory
            let historyCount = max(history.count, 1)
            for (idx, framePoints) in history.enumerated() where framePoints.count > 1 {
                let age = Double(idx + 1) / Double(historyCount + 1)
                let path = tracePath(for: framePoints)
                layer.stroke(
                    path,
                    with: .color(accent.opacity(0.08 + age * 0.24)),
                    style: StrokeStyle(lineWidth: 0.85, lineCap: .round, lineJoin: .round)
                )
            }

            if engine.vectorscopePoints.count > 1 {
                let livePath = tracePath(for: engine.vectorscopePoints)
                // Soft outer glow
                layer.stroke(
                    livePath,
                    with: .color(accent.opacity(0.32)),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                )
                // Crisp bright filament core
                layer.stroke(
                    livePath,
                    with: .color(ink.opacity(0.92)),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
                )
            }

            // Subtle phosphor center dot
            let centerDot = CGRect(x: center.x - 1.8, y: center.y - 1.8, width: 3.6, height: 3.6)
            layer.fill(Path(ellipseIn: centerDot), with: .color(ink.opacity(0.55)))
        }

        // Bottom bar: Stereo correlation meter + LUFS badge
        let barY = size.height - 26
        let barWidth = min(size.width * 0.46, 170)
        let barRect = CGRect(x: 20, y: barY - 3, width: barWidth, height: 6)
        context.fill(Path(roundedRect: barRect, cornerRadius: 3), with: .color(ink.opacity(0.12)))
        let corrNorm = CGFloat(((engine.stereoCorrelation + 1) * 0.5).clamped(0, 1))
        let thumbX = barRect.minX + barRect.width * corrNorm
        let fillRect = CGRect(x: min(barRect.midX, thumbX), y: barRect.minY, width: max(abs(thumbX - barRect.midX), 4), height: barRect.height)
        context.fill(Path(roundedRect: fillRect, cornerRadius: 3), with: .color(accent))
        context.draw(
            Text(String(format: "Stereo %+.2f", engine.stereoCorrelation))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundColor(labelColor),
            at: CGPoint(x: barRect.minX + 40, y: barY - 16)
        )

        drawLufsBadge(engine.momentaryLufs, in: &context, at: CGPoint(x: size.width - 58, y: barY), ink: ink)
    }

    private func drawVUMeter(
        _ engine: VisualizerEngine,
        in context: inout GraphicsContext,
        size: CGSize,
        accent: Color,
        ink: Color,
        labelColor: Color
    ) {
        let pivot = CGPoint(x: size.width / 2, y: size.height * 0.78)
        let arcRadius = min(size.width * 0.42, size.height * 0.56)
        let startAngle = Angle.degrees(-134)
        let endAngle = Angle.degrees(-46)

        func angle(forVu db: Float) -> Angle {
            let t = Double(((db + 20) / 23).clamped(0, 1))
            let deg = startAngle.degrees + (endAngle.degrees - startAngle.degrees) * t
            return Angle.degrees(deg)
        }

        // White scale (-20 .. 0 VU) + Red overload zone (0 .. +3 VU)
        var mainArc = Path()
        mainArc.addArc(center: pivot, radius: arcRadius, startAngle: startAngle, endAngle: angle(forVu: 0), clockwise: false)
        context.stroke(mainArc, with: .color(ink.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))

        var redArc = Path()
        redArc.addArc(center: pivot, radius: arcRadius, startAngle: angle(forVu: 0), endAngle: endAngle, clockwise: false)
        context.stroke(redArc, with: .color(Color(red: 0.94, green: 0.22, blue: 0.20)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

        let marks: [(Float, String)] = [(-20, "20"), (-10, "10"), (-7, "7"), (-5, "5"), (-3, "3"), (-2, "2"), (-1, "1"), (0, "0"), (1, "+1"), (2, "+2"), (3, "+3")]
        for (db, text) in marks {
            let rad = CGFloat(angle(forVu: db).radians)
            let inner = CGPoint(x: pivot.x + cos(rad) * (arcRadius - 8), y: pivot.y + sin(rad) * (arcRadius - 8))
            let outer = CGPoint(x: pivot.x + cos(rad) * (arcRadius + 6), y: pivot.y + sin(rad) * (arcRadius + 6))
            let labelPt = CGPoint(x: pivot.x + cos(rad) * (arcRadius + 22), y: pivot.y + sin(rad) * (arcRadius + 22))
            var tick = Path()
            tick.move(to: inner)
            tick.addLine(to: outer)
            let isRed = db > 0
            context.stroke(tick, with: .color(isRed ? Color(red: 0.94, green: 0.22, blue: 0.20) : ink.opacity(0.80)), lineWidth: 1.5)
            context.draw(
                Text(text).font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundColor(isRed ? Color(red: 0.94, green: 0.22, blue: 0.20) : ink.opacity(0.85)),
                at: labelPt
            )
        }

        // Sweeping orange needle
        let needleRad = CGFloat(angle(forVu: engine.vuDb).radians)
        let tip = CGPoint(x: pivot.x + cos(needleRad) * (arcRadius + 4), y: pivot.y + sin(needleRad) * (arcRadius + 4))
        var needle = Path()
        needle.move(to: pivot)
        needle.addLine(to: tip)
        let needleColor = Color(red: 1.0, green: 0.42, blue: 0.14)
        context.stroke(needle, with: .color(needleColor.opacity(0.32)), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        context.stroke(needle, with: .color(needleColor), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))

        let cap = CGRect(x: pivot.x - 10, y: pivot.y - 10, width: 20, height: 20)
        context.fill(Path(ellipseIn: cap), with: .color(ink.opacity(0.24)))

        context.draw(
            Text("VU").font(.system(size: 12, weight: .heavy)).foregroundColor(labelColor),
            at: CGPoint(x: pivot.x, y: pivot.y - arcRadius * 0.46)
        )
        drawLufsBadge(engine.momentaryLufs, in: &context, at: CGPoint(x: size.width / 2, y: 24), ink: ink)
    }

    private func drawWaveform(
        _ engine: VisualizerEngine,
        in context: inout GraphicsContext,
        size: CGSize,
        accent: Color,
        ink: Color,
        labelColor: Color
    ) {
        let samples = engine.waveform
        let mid = size.height / 2
        let amplitude = size.height * 0.34
        var axis = Path()
        axis.move(to: CGPoint(x: 16, y: mid))
        axis.addLine(to: CGPoint(x: size.width - 16, y: mid))
        context.stroke(axis, with: .color(ink.opacity(0.18)), lineWidth: 1)

        var path = Path()
        let plotWidth = max(size.width - 32, 1)
        let step = plotWidth / CGFloat(max(samples.count - 1, 1))
        for (i, sample) in samples.enumerated() {
            let point = CGPoint(x: 16 + CGFloat(i) * step, y: mid - CGFloat(sample) * amplitude)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        context.stroke(path, with: .color(accent.opacity(0.30)), style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        drawLufsBadge(engine.momentaryLufs, in: &context, at: CGPoint(x: size.width / 2, y: 22), ink: ink)
    }

    private func drawParticles(
        _ engine: VisualizerEngine,
        in context: inout GraphicsContext,
        size: CGSize,
        accent: Color,
        ink: Color
    ) {
        let origin = CGPoint(x: size.width * 0.5, y: size.height * 0.88)
        let maxR = min(size.width * 0.44, size.height * 0.76)

        // Subtle polar reference arcs and L / M / R radial guides
        for scale in [0.5, 1.0] as [CGFloat] {
            var arc = Path()
            arc.addArc(center: origin, radius: maxR * scale, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            context.stroke(arc, with: .color(ink.opacity(scale == 1.0 ? 0.16 : 0.09)), lineWidth: 1)
        }
        for angleDeg in [-90.0, -45.0, 0.0, 45.0, 90.0] {
            let rad = (-90.0 + angleDeg) * .pi / 180.0
            var ray = Path()
            ray.move(to: CGPoint(x: origin.x + cos(rad) * maxR * 0.18, y: origin.y + sin(rad) * maxR * 0.18))
            ray.addLine(to: CGPoint(x: origin.x + cos(rad) * maxR, y: origin.y + sin(rad) * maxR))
            context.stroke(ray, with: .color(ink.opacity(angleDeg == 0 ? 0.14 : 0.08)), lineWidth: 0.9)
        }
        let labelFont = Font.system(size: 10, weight: .semibold).monospaced()
        context.draw(Text("L").font(labelFont).foregroundColor(ink.opacity(0.45)), at: CGPoint(x: origin.x - maxR - 10, y: origin.y - 4))
        context.draw(Text("M").font(labelFont).foregroundColor(ink.opacity(0.45)), at: CGPoint(x: origin.x, y: origin.y - maxR - 10))
        context.draw(Text("R").font(labelFont).foregroundColor(ink.opacity(0.45)), at: CGPoint(x: origin.x + maxR + 10, y: origin.y - 4))

        for p in engine.particles where p.alpha > 0.015 {
            let screenAngle = -CGFloat.pi / 2 + CGFloat(p.angle)
            let r = CGFloat(p.radius) * maxR
            let px = origin.x + cos(screenAngle) * r
            let py = origin.y + sin(screenAngle) * r
            let dotRect = CGRect(x: px - p.size, y: py - p.size, width: p.size * 2, height: p.size * 2)
            context.fill(Path(ellipseIn: dotRect), with: .color(accent.opacity(p.alpha * 0.92)))
        }
    }

    private func drawLufsBadge(_ lufs: Float, in context: inout GraphicsContext, at point: CGPoint, ink: Color) {
        let text = lufs <= -59 ? "– LUFS" : String(format: "%.1f LUFS", lufs)
        let pill = CGRect(x: point.x - 48, y: point.y - 11, width: 96, height: 22)
        context.fill(Path(roundedRect: pill, cornerRadius: 11), with: .color(ink.opacity(0.08)))
        context.stroke(Path(roundedRect: pill, cornerRadius: 11), with: .color(ink.opacity(0.14)), lineWidth: 0.75)
        context.draw(
            Text(text).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundColor(ink.opacity(0.85)),
            at: point
        )
    }
}
