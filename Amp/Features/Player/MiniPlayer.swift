import SwiftUI

/// Constants shared by the compact player's gestures and progress hit target.
enum MiniPlayerMetrics {
    static let artworkVerticalInset: CGFloat = 9
    static let height: CGFloat = ArtworkSize.miniPlayer + artworkVerticalInset * 2
    static let horizontalInset: CGFloat = 12
    static let columnSpacing: CGFloat = 9
    static let cornerRadius: CGFloat = 24
    static let artworkCornerRadius: CGFloat = 10
    static let titleSize: CGFloat = 14.5
    static let subtitleSize: CGFloat = 11.5
    static let textSpacing: CGFloat = 1
    static let textHeight: CGFloat = 34
    static let progressHeight: CGFloat = ArtworkSize.miniPlayer - textHeight
    static let progressLineHeight: CGFloat = 3
    static let progressThumbSize: CGFloat = 9
    static let playSize: CGFloat = 17
    static let buttonWidth: CGFloat = 40
    static let compactHeight: CGFloat = 50
    static let compactArtworkSize: CGFloat = 34
    static let compactArtworkCornerRadius: CGFloat = 8
    static let compactCornerRadius: CGFloat = 25
    static let compactHorizontalInset: CGFloat = 10
    static let compactButtonSize: CGFloat = 34
    static let swipeThreshold: CGFloat = 48
    static let dragDistance: CGFloat = 10
    static let transitionDuration = 0.45
    static let reducedTransitionDuration = 0.16
    static let maximumOffset: CGFloat = 36
    static let seekLabel = "Mini player progress"
    static let nextLabel = "Next track"
    static let previousLabel = "Previous track"
    static let openLabel = "Open Now Playing"
    static let artworkLabel = "Open Now Playing artwork"
    static let openHint = "Tap to open. Swipe left or right to change tracks; swipe up to open."
}

struct MiniPlayer: View {
    let song: Song
    var compactFraction: CGFloat = 0
    let onOpen: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerDock.self) private var dock
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var translation = CGSize.zero
    @GestureState private var miniDragActive = false
    @State private var gestureMode = 0
    @State private var frames = ArtworkSlideQueue<MiniPlayerFrame>()
    @State private var transitionProgress = 1.0
    @State private var settlement: Task<Void, Never>?
    @State private var swipeTrackChangePulse = 0

    private var visibleFrame: MiniPlayerFrame {
        frames.current ?? MiniPlayerFrame(id: player.state.currentEntry?.id.uuidString ?? String(song.id), song: song)
    }

    var body: some View {
        let state = player.state
        let entry = state.currentEntry?.id
        let c = min(max(compactFraction, 0), 1)
        let artSide = ArtworkSize.miniPlayer + (MiniPlayerMetrics.compactArtworkSize - ArtworkSize.miniPlayer) * c
        let artCorner = MiniPlayerMetrics.artworkCornerRadius + (MiniPlayerMetrics.compactArtworkCornerRadius - MiniPlayerMetrics.artworkCornerRadius) * c
        let hInset = MiniPlayerMetrics.horizontalInset + (MiniPlayerMetrics.compactHorizontalInset - MiniPlayerMetrics.horizontalInset) * c
        let compactVInset = (MiniPlayerMetrics.compactHeight - MiniPlayerMetrics.compactArtworkSize) / 2
        let vInset = MiniPlayerMetrics.artworkVerticalInset + (compactVInset - MiniPlayerMetrics.artworkVerticalInset) * c
        let pillHeight = MiniPlayerMetrics.height + (MiniPlayerMetrics.compactHeight - MiniPlayerMetrics.height) * c
        let buttonSide = MiniPlayerMetrics.buttonWidth + (MiniPlayerMetrics.compactButtonSize - MiniPlayerMetrics.buttonWidth) * c
        let progressReveal = 1 - PlayerDockMotion.smoothstep(0.0, 0.45, c)
        let progressHeight = MiniPlayerMetrics.progressHeight * progressReveal

        HStack(spacing: MiniPlayerMetrics.columnSpacing) {
            openButton(entry: entry, identifier: "openNowPlayingArtwork", label: MiniPlayerMetrics.artworkLabel) {
                MiniTrackTransition(current: visibleFrame, outgoing: frames.outgoing, progress: transitionProgress,
                                    direction: frames.direction, slides: false, reduceMotion: reduceMotion) { frame in
                    SongArtworkView(song: frame.id == visibleFrame.id && frame.song.id == song.id ? song : frame.song,
                                    maxPixels: Int(ArtworkSize.miniPlayer * 3))
                }
                    .frame(width: artSide, height: artSide)
                    .clipShape(RoundedRectangle(cornerRadius: artCorner, style: .continuous))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.12), radius: 6, y: 2)
                    .opacity(dock.coversMiniArt ? 0 : 1)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { rect in
                        guard rect.width > 0, rect.height > 0 else { return }
                        dock.reportMiniArt(MiniArt(rect: rect, corner: artCorner))
                    }
            }
            VStack(spacing: 0) {
                openButton(entry: entry, identifier: "openNowPlaying", label: MiniPlayerMetrics.openLabel) {
                    MiniTrackTransition(current: visibleFrame, outgoing: frames.outgoing, progress: transitionProgress,
                                        direction: frames.direction, slides: true, reduceMotion: reduceMotion) { frame in
                        let track = frame.id == visibleFrame.id && frame.song.id == song.id ? song : frame.song
                        VStack(alignment: .leading, spacing: MiniPlayerMetrics.textSpacing) {
                            Text(track.title).font(.system(size: MiniPlayerMetrics.titleSize, weight: .semibold))
                                .foregroundStyle(palette.onSurface).lineLimit(1)
                            Text(track.subtitle).font(.system(size: MiniPlayerMetrics.subtitleSize))
                                .foregroundStyle(palette.onSurfaceVariant).lineLimit(1)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: c > 0.5 ? .leading : .bottomLeading)
                    }
                    .frame(maxWidth: .infinity,
                           minHeight: min(MiniPlayerMetrics.textHeight, artSide),
                           maxHeight: min(MiniPlayerMetrics.textHeight, artSide))
                }
                if progressHeight > 0.5 {
                    MiniPlayerProgress(durationMs: state.durationMs, entryID: entry)
                        .id(entry)
                        .frame(height: progressHeight)
                        .opacity(Double(progressReveal))
                        .allowsHitTesting(c < 0.2)
                }
            }
            .frame(maxWidth: .infinity)
            Button { player.togglePlayPause() } label: {
                playbackLabel(isPlaying: state.isPlaying, circleSize: buttonSide, iconScale: 1 - 0.12 * c)
                    .frame(width: buttonSide, height: artSide)
                    .contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .frame(width: buttonSide, height: artSide)
            .contentShape(Rectangle())
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("miniPlayerPlayPause")
        }
        .foregroundStyle(palette.onSurface)
        .buttonStyle(FloatingControlPressStyle())
        .padding(.horizontal, hInset)
        .padding(.vertical, vInset)
        .frame(height: pillHeight)
        .contentShape(Rectangle())
        .sensoryFeedback(.impact(weight: .medium, intensity: 0.75), trigger: swipeTrackChangePulse)
        .onChange(of: entry, initial: true) { _, _ in
            let frame = MiniPlayerFrame(id: entry?.uuidString ?? String(song.id), song: song)
            if frames.offer(frame, direction: player.artworkDirection) { animateTrackChange() }
        }
        .onChange(of: reduceMotion) { _, reduced in
            if reduced { settlement?.cancel(); frames.settleImmediately(); transitionProgress = 1 }
        }
        .onChange(of: miniDragActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard !miniDragActive, gestureMode == 2 else { return }
                gestureMode = 0
                if !router.showsNowPlaying {
                    dock.close()
                }
            }
        }
        .onDisappear { settlement?.cancel() }
    }

    private func animateTrackChange() {
        settlement?.cancel()
        var instant = Transaction(animation: nil); instant.disablesAnimations = true
        withTransaction(instant) { transitionProgress = 0 }
        let duration = reduceMotion ? MiniPlayerMetrics.reducedTransitionDuration : MiniPlayerMetrics.transitionDuration
        settlement = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: duration)) { transitionProgress = 1 }
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            var next = false
            withTransaction(instant) { next = frames.finish() }
            if next { animateTrackChange() }
            else { settlement = nil }
        }
    }

    @ViewBuilder private func playbackLabel(isPlaying: Bool, circleSize: CGFloat = 42, iconScale: CGFloat = 1) -> some View {
        let glyph = Image(systemName: isPlaying ? "pause.fill" : "play.fill")
            .font(.system(size: MiniPlayerMetrics.playSize * iconScale, weight: .bold))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: circleSize, height: circleSize)
        if #available(iOS 26.0, *), settings.glassEnabled {
            // Bind native interaction to this bounded control, rather than an
            // interactive shape in its background that can adopt the card's frame.
            glyph
                .background(Circle().fill(Color.white.opacity(colorScheme == .dark ? 0.10 : 0.55)))
                .glassEffect(.regular.interactive(), in: .circle)
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.08), radius: 6, y: 2)
        } else {
            glyph.background(Circle().fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07)))
        }
    }

    /// Both open areas share gestures; progress and play/pause remain independent siblings.
    private func openButton<Label: View>(entry: UUID?, identifier: String, label: String,
                                         @ViewBuilder content: () -> Label) -> some View {
        Button(action: onOpen) {
            let dragX = gestureMode == 2 ? 0 : translation.width
            content()
                .offset(x: reduceMotion ? 0 : min(max(dragX, -MiniPlayerMetrics.maximumOffset), MiniPlayerMetrics.maximumOffset))
                .contentShape(Rectangle())
        }
        .buttonStyle(FloatingControlPressStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .accessibilityValue("\(song.title), \(song.subtitle)")
        .accessibilityHint(MiniPlayerMetrics.openHint)
        .accessibilityAction(named: MiniPlayerMetrics.nextLabel) { player.skipNext() }
        .accessibilityAction(named: MiniPlayerMetrics.previousLabel) { player.skipToPreviousItem() }
        .highPriorityGesture(DragGesture(minimumDistance: MiniPlayerMetrics.dragDistance, coordinateSpace: .global)
            .updating($miniDragActive) { _, active, _ in active = true }
            .updating($translation) { value, state, _ in state = value.translation }
            .onChanged { value in
                guard player.state.currentEntry?.id == entry else { return }
                let delta = value.translation
                if gestureMode == 0 {
                    if abs(delta.width) > abs(delta.height) * 1.15 {
                        gestureMode = 1
                    } else if delta.height < 0, -delta.height > abs(delta.width) {
                        gestureMode = 2
                    } else {
                        return
                    }
                }
                if gestureMode == 2 {
                    dock.holdMiniPull(distance: max(-delta.height, 0))
                }
            }
            .onEnded { value in
                let mode = gestureMode
                gestureMode = 0
                guard player.state.currentEntry?.id == entry else {
                    if mode == 2 { dock.close() }
                    return
                }
                let delta = value.translation
                if mode == 2 {
                    let pullDistance = max(-delta.height, 0)
                    let screenVelocityY = (value.predictedEndTranslation.height - delta.height) * 4
                    let upwardSpeed = -screenVelocityY
                    let span = PlayerDockMotion.dragSpan(for: dock.travel)
                    let shouldOpen = abs(upwardSpeed) >= PlayerDockMotion.flickSpeed
                        ? upwardSpeed > 0
                        : pullDistance > span * 0.22
                    if shouldOpen {
                        dock.open(velocity: screenVelocityY)
                        onOpen()
                    } else {
                        dock.close(velocity: max(screenVelocityY, 0))
                    }
                    return
                }
                if abs(delta.width) > abs(delta.height) * 1.3, abs(delta.width) >= MiniPlayerMetrics.swipeThreshold {
                    if delta.width < 0 { player.skipNext() } else { player.skipToPreviousItem() }
                    if player.state.currentEntry?.id != entry {
                        swipeTrackChangePulse += 1
                    }
                } else if -delta.height >= MiniPlayerMetrics.swipeThreshold, abs(delta.height) > abs(delta.width) * 1.3 {
                    onOpen()
                } else if max(abs(delta.width), abs(delta.height)) < 24 {
                    onOpen()
                }
            })
    }
}

private struct MiniPlayerFrame: Identifiable {
    let id: String
    let song: Song
}

/// Only the metadata slides. Artwork dissolves in place, outside the progress and controls.
private struct MiniTrackTransition<Content: View>: View, Animatable {
    let current: MiniPlayerFrame
    let outgoing: MiniPlayerFrame?
    var progress: Double
    let direction: Int
    let slides: Bool
    let reduceMotion: Bool
    @ViewBuilder let content: (MiniPlayerFrame) -> Content
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ForEach([outgoing, current].compactMap { $0 }) { frame in
                    let incoming = frame.id == current.id
                    let phase = progress.clamped(0, 1)
                    content(frame)
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                        .offset(x: slides && !reduceMotion && outgoing != nil
                                ? geometry.size.width * CGFloat(direction) * (incoming ? 1 - phase : -phase) : 0)
                        .opacity(outgoing == nil ? 1 : (!slides || reduceMotion ? (incoming ? phase : 1) : 1))
                }
            }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }
        .allowsHitTesting(false)
    }
}

/// Seek has its own gesture region, separate from the song's horizontal swipe.
private struct MiniPlayerProgress: View {
    let durationMs: Int64
    let entryID: UUID?
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.palette) private var palette
    @State private var preview: Int64?

    var body: some View {
        let paused = !player.state.isPlaying || preview != nil || router.showsNowPlaying || scenePhase != .active
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: paused)) { _ in
            let position = preview ?? player.displayPositionMs()
            GeometryReader { geometry in
                let fraction = durationMs > 0 ? min(max(Double(position) / Double(durationMs), 0), 1) : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.onSurfaceVariant.opacity(0.25)).frame(height: MiniPlayerMetrics.progressLineHeight)
                    Capsule().fill(palette.primary).frame(width: geometry.size.width * fraction, height: MiniPlayerMetrics.progressLineHeight)
                    if preview != nil {
                        Circle().fill(palette.primary).frame(width: MiniPlayerMetrics.progressThumbSize, height: MiniPlayerMetrics.progressThumbSize)
                            .offset(x: min(max(geometry.size.width * fraction - MiniPlayerMetrics.progressThumbSize / 2, 0),
                                           max(geometry.size.width - MiniPlayerMetrics.progressThumbSize, 0)))
                    }
                }
                .frame(height: geometry.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard player.state.currentEntry?.id == entryID, durationMs > 0 else { return }
                        preview = FullTrackWaveformGeometry(durationMs: durationMs, width: geometry.size.width).position(at: value.location.x)
                    }
                    .onEnded { value in
                        defer { preview = nil }
                        guard player.state.currentEntry?.id == entryID, durationMs > 0 else { return }
                        player.seek(to: FullTrackWaveformGeometry(durationMs: durationMs, width: geometry.size.width).position(at: value.location.x))
                    })
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(MiniPlayerMetrics.seekLabel)
            .accessibilityIdentifier("miniPlayerProgress")
            .accessibilityValue("\(formatDuration(position)) of \(formatDuration(durationMs))")
            .accessibilityAdjustableAction { direction in
                let delta: Int64 = direction == .increment ? 10_000 : -10_000
                player.seek(to: min(max(player.currentPositionMs() + delta, 0), durationMs))
            }
        }
        .disabled(durationMs <= 0)
        .onChange(of: entryID) { _, _ in preview = nil }
        .onDisappear { preview = nil }
    }
}
