import SwiftUI
import AVFoundation
import AVKit

enum AppLyricsMotion {
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion
            ? .linear(duration: 0.16)
            : .spring(response: 0.42, dampingFraction: 0.88)
    }
}

/// Full-bleed artwork player with waveform transport and compact library navigation.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(SoundStore.self) private var sound
    @Environment(PlayerDock.self) private var dock
    @Environment(\.playerForegroundInk) private var playerInk
    @Environment(\.playerArtworkPresent) private var playerArtworkPresent
    @Environment(\.colorScheme) private var themeScheme
    @Environment(\.palette) private var palette
    @Environment(\.playerReduceMotion) private var reduceMotion
    @Environment(\.appNavigationBottomInset) private var navigationBottomInset
    @Environment(\.appNavigationIsShared) private var sharedNavigation
    @State private var artworkDrag = 0.0
    @State private var artworkGestureMode = 0
    @State private var artworkGestureEntry: UUID?
    @State private var dismissDragActive = false
    @State private var artworkDominant: UInt32? = nil
    @State private var artworkDominantPath: String? = nil
    @State private var artworkRevision = 0
    let drag: PlayerDragState
    @State private var showsQueue = false
    @State private var showsMarks = false
    @State private var marksRevision = 0
    @State private var showsVisualizer = false
    @State private var showsAudioDetails = false
    @State private var showsSleepTimer = false
    @State private var showsOptionsCard = false
    @AppStorage("player.technicalBadgeMode") private var technicalBadgeMode = 0
    @State private var optionsSourceFrame: CGRect = .zero
    @GestureState private var artworkGestureActive = false
    @GestureState private var dismissGestureActive = false

    private var effectiveDominant: UInt32 {
        if let path = player.state.currentSong?.url.path, artworkDominantPath == path, let artworkDominant {
            return artworkDominant
        }
        if let url = player.state.currentSong?.url,
           let cached = LyricsPaletteCache.shared.cachedPalette(for: url) {
            return cached.artworkDominant
        }
        return artworkDominant ?? LyricsPalette.fallback.artworkDominant
    }

    private var artworkControls: PlayerBackdropPalette.ControlColors? {
        guard playerArtworkPresent, settings.customTheme == nil else { return nil }
        let bg = settings.playerBackground
        return PlayerBackdropPalette.controlColors(
            for: Color(argb: effectiveDominant),
            style: bg.gradientStyle,
            scheme: themeScheme,
            colorStyle: bg.controlColorStyle
        )
    }

    var body: some View {
        let state = player.state
        let artworkURL = state.currentSong?.url
        let hideForLyrics = router.showsLyrics
        let titleExitX: CGFloat = (hideForLyrics && !reduceMotion) ? -26 : 0
        let titleExitY: CGFloat = (hideForLyrics && !reduceMotion) ? 40 : 0
        let titleExitScale: CGFloat = (hideForLyrics && !reduceMotion) ? 0.92 : 1.0
        let controlsExitY: CGFloat = (hideForLyrics && !reduceMotion) ? 26 : 0
        let controlsExitScale: CGFloat = (hideForLyrics && !reduceMotion) ? 0.97 : 1.0
        let titleLyricsAnim: Animation = hideForLyrics
            ? .easeOut(duration: reduceMotion ? 0.12 : 0.22)
            : AppLyricsMotion.animation(reduceMotion: reduceMotion)
        let controlsLyricsAnim: Animation = hideForLyrics
            ? .easeOut(duration: reduceMotion ? 0.12 : 0.18)
            : AppLyricsMotion.animation(reduceMotion: reduceMotion)

        GeometryReader { geometry in
            if let current = state.currentSong {
                let song = library.songs.first(where: { $0.id == current.id }) ?? current
                let width = geometry.size.width
                let height = geometry.size.height
                ZStack {
                    Color.clear.contentShape(Rectangle())
                        .gesture(dismissPullGesture())
                        .accessibilityAction(named: "Close player") { close() }
                    artworkInteraction(width: width)
                        .frame(width: width, height: height * 0.55)
                        .position(x: width / 2, y: height * 0.275)
                    Button { reveal(song, album: false) } label: {
                        Text(song.title)
                        .font(.system(size: PlayerButtonConstants.titleSize * PlayerLayoutMetrics.titleScale, weight: PlayerButtonConstants.titleWeight))
                        .lineLimit(1).minimumScaleFactor(0.75)
                    }
                        .accessibilityIdentifier("nowPlayingTitle")
                        .frame(width: width - 32).position(x: width / 2, y: height * PlayerArtworkComposition.titleCentreH)
                        .simultaneousGesture(dismissPullGesture())
                        .offset(x: titleExitX, y: titleExitY)
                        .scaleEffect(titleExitScale)
                        .opacity(hideForLyrics ? 0 : 1)
                        .animation(titleLyricsAnim, value: hideForLyrics)
                    artistAlbumMenu(song)
                        .accessibilityIdentifier("nowPlayingAlbum")
                        .frame(width: width - 32).position(x: width / 2, y: height * 0.633)
                        .simultaneousGesture(dismissPullGesture())
                        .offset(x: titleExitX, y: titleExitY)
                        .scaleEffect(titleExitScale)
                        .opacity(hideForLyrics ? 0 : 1)
                        .animation(titleLyricsAnim, value: hideForLyrics)
                    referenceOptions(song, state: state, width: width)
                        .frame(width: width, height: 48).position(x: width / 2, y: height * PlayerLayoutMetrics.secondaryCentreH)
                        .offset(y: controlsExitY)
                        .scaleEffect(controlsExitScale)
                        .opacity(hideForLyrics ? 0 : 1)
                        .animation(controlsLyricsAnim, value: hideForLyrics)
                    let waveformHeight = height * PlayerLayoutMetrics.waveformHeightH
                    let waveformCentreY = height * PlayerLayoutMetrics.transportCentreH
                    let waveformBottom = waveformCentreY + waveformHeight / 2
                    let navCentreY = AppNavigationMetrics.centreY(height: height, safeAreaBottom: navigationBottomInset)
                    let navTop = navCentreY - (settings.playerBackground.navBarCapsule ? AppNavigationMetrics.capsuleHeight / 2 : 16)
                    let bitrateCentreY = (waveformBottom + navTop) / 2
                    ProgressSection(song: song, screenWidth: width, marksRevision: marksRevision, controlColors: artworkControls) { controls(state, width: width) }
                        .frame(width: width - 20, height: waveformHeight)
                        .position(x: width / 2, y: waveformCentreY)
                        .offset(y: controlsExitY)
                        .scaleEffect(controlsExitScale)
                        .opacity(hideForLyrics ? 0 : 1)
                        .animation(controlsLyricsAnim, value: hideForLyrics)
                    technicalBadge(song: song, state: state)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: technicalBadgeMode)
                        .frame(width: width - 24)
                        .position(x: width / 2, y: bitrateCentreY)
                        .simultaneousGesture(dismissPullGesture())
                        .offset(y: controlsExitY)
                        .opacity(hideForLyrics ? 0 : 1)
                        .animation(controlsLyricsAnim, value: hideForLyrics)
                    if !sharedNavigation {
                        referenceNavigation(width: width)
                            .position(x: width / 2, y: navCentreY)
                            .offset(y: (hideForLyrics && !reduceMotion) ? 22 : 0)
                            .opacity(hideForLyrics ? 0 : 1)
                            .animation(controlsLyricsAnim, value: hideForLyrics)
                    }
                }
                .modifier(PlayerDockControlsMotion(reduceMotion: reduceMotion))
                .foregroundStyle(playerInk)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: effectiveDominant)
            } else {
                ZStack {
                    Color.clear.contentShape(Rectangle())
                        .gesture(dismissPullGesture())
                    EmptyState(message: "Nothing is playing. Pick a song from your library.", systemImage: "music.note")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                    if !sharedNavigation {
                        referenceNavigation(width: geometry.size.width)
                            .position(x: geometry.size.width / 2,
                                      y: AppNavigationMetrics.centreY(height: geometry.size.height, safeAreaBottom: navigationBottomInset))
                    }
                }
                .modifier(PlayerDockControlsMotion(reduceMotion: reduceMotion))
                .opacity(hideForLyrics ? 0 : 1)
                .animation(controlsLyricsAnim, value: hideForLyrics)
            }
        }
        .allowsHitTesting(!router.showsLyrics)
        .accessibilityHidden(router.showsLyrics)
        .ignoresSafeArea()
        .persistentSystemOverlays(.visible)
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            backdrop(state.currentSong)
                .ignoresSafeArea()
                .modifier(PlayerDockBackdropFade(reduceMotion: reduceMotion))
        }
        .modifier(PlayerForegroundMotion(drag: drag, externallyFaded: true))
        .onReceive(NotificationCenter.default.publisher(for: ArtworkLoader.didChange)) { note in
            if note.object as? String == artworkURL?.path { artworkRevision += 1 }
        }
        .task(id: "\(artworkURL?.path ?? "")|\(artworkRevision)") {
            guard let artworkURL else { return }
            let sampled = await LyricsPaletteCache.shared.palette(for: artworkURL)
            guard !Task.isCancelled else { return }
            artworkDominant = sampled.artworkDominant
            artworkDominantPath = artworkURL.path
        }
        .onChange(of: artworkGestureActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard !artworkGestureActive, artworkGestureMode != 0 else { return }
                artworkGestureMode = 0
                artworkGestureEntry = nil
                restoreArtworkDrag()
                dock.abandonHold(settlingOpen: true)
            }
        }
        .onChange(of: dismissGestureActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard !dismissGestureActive, dismissDragActive else { return }
                dismissDragActive = false
                dock.abandonHold(settlingOpen: true)
            }
        }
        .onChange(of: dock.isMoving, initial: true) { _, active in player.setVisualMotion(.presentation, active: active) }
        .onAppear { dock.playerDidAppear() }
        .onDisappear {
            dock.playerDidDisappear()
            player.setVisualMotion(.presentation, active: false)
            player.setVisualMotion(.carousel, active: false)
        }
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) { toast }
        .overlay {
            if showsSleepTimer {
                SleepTimerOverlay(
                    dominantColor: Color(argb: effectiveDominant),
                    controlColors: artworkControls
                ) {
                    showsSleepTimer = false
                }
                .zIndex(20)
            }
            if showsOptionsCard, let current = state.currentSong {
                let live = library.songs.first(where: { $0.id == current.id }) ?? current
                NowPlayingOptionsOverlay(
                    song: live,
                    sourceFrame: optionsSourceFrame,
                    onQueue: { showsQueue = true },
                    onPlaylist: { router.songsForPlaylist = [live] },
                    onVisualizer: { showsVisualizer = true },
                    onInfoTags: { router.songForDetails = live },
                    onLyrics: { openLyrics() },
                    onEqualizer: { router.open(Tool.equalizer) },
                    onSleepTimer: { showsSleepTimer = true },
                    onArtist: {
                        if live.artistId != 0 && library.artist(live.artistId) != nil {
                            close()
                            router.select(.library)
                            router.open(.artist(live.artistId))
                        } else {
                            reveal(live, album: false)
                        }
                    },
                    onAlbum: {
                        if live.albumId != 0 && library.album(live.albumId) != nil {
                            close()
                            router.select(.library)
                            router.open(.album(live.albumId))
                        } else {
                            reveal(live, album: true)
                        }
                    },
                    onShare: { router.share(live, actions: actions) },
                    onDelete: { actions.songPendingDeletion = live },
                    onDismiss: { showsOptionsCard = false }
                )
                .zIndex(22)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: actions.message)
        .routerSheets(active: true)
        .sheet(isPresented: $showsQueue) {
            QueueSheet()
                .environment(\.palette, nowPlayingSheetPalette)
                .preferredColorScheme(themeScheme)
        }
        .sheet(isPresented: $showsMarks, onDismiss: { marksRevision += 1 }) {
            MarksSheet()
                .environment(\.palette, nowPlayingSheetPalette)
                .preferredColorScheme(themeScheme)
        }
        .sheet(isPresented: $showsAudioDetails) {
            AudioDetailsView()
                .environment(\.palette, nowPlayingSheetPalette)
                .preferredColorScheme(themeScheme)
        }
        .fullScreenCover(isPresented: $showsVisualizer) { VisualizerView().preferredColorScheme(themeScheme) }
    }

    private var nowPlayingSheetPalette: AppPalette {
        guard playerArtworkPresent, settings.customTheme == nil else { return palette }
        return palette.tinted(for: Color(argb: effectiveDominant), scheme: themeScheme)
    }

    private func artworkInteraction(width: CGFloat) -> some View {
        Rectangle().fill(Color.white.opacity(0.001))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .local)
            .updating($artworkGestureActive) { _, active, _ in active = true }
            .onChanged { sample in
                if artworkGestureMode == 0 {
                    if HorizontalGestureIntent.accepts(sample.translation) { artworkGestureMode = 1 }
                    else if sample.translation.height > abs(sample.translation.width) { artworkGestureMode = 2 }
                    else { return }
                    artworkGestureEntry = player.state.currentEntry?.id
                }
                guard artworkGestureEntry == player.state.currentEntry?.id else { return }
                if artworkGestureMode == 1 {
                    let direction = sample.translation.width < 0 ? 1 : -1
                    let available = canSwipeArtwork(direction)
                    artworkDrag = Double(sample.translation.width / max(width, 1)).clamped(-0.95, 0.95) * (available ? 1 : 0.12)
                } else { pulled(sample.translation.height) }
            }
            .onEnded { sample in
                defer { artworkGestureMode = 0; artworkGestureEntry = nil }
                guard artworkGestureEntry == player.state.currentEntry?.id else { restoreArtworkDrag(); return }
                if artworkGestureMode == 1 {
                    let velocity = (sample.predictedEndTranslation.width - sample.translation.width) * 5
                    let direction = ArtworkSwipeIntent.direction(translation: Double(sample.translation.width),
                        velocity: Double(velocity), width: Double(width),
                        canNext: canSwipeArtwork(1), canPrevious: canSwipeArtwork(-1))
                    if direction > 0 { player.skipNext() }
                    else if direction < 0 { player.skipToPreviousItem() }
                    else { restoreArtworkDrag() }
                } else if artworkGestureMode == 2 {
                    pullEnded(sample.translation.height, sample.predictedEndTranslation.height)
                } else { restoreArtworkDrag() }
            })
        .accessibilityElement()
        .accessibilityLabel("Album artwork")
        .accessibilityIdentifier("nowPlayingArtwork")
        .accessibilityAction(named: "Next track") { player.skipNext() }
        .accessibilityAction(named: "Previous track") { player.skipToPreviousItem() }
    }

    private func canSwipeArtwork(_ direction: Int) -> Bool {
        let state = player.state
        let index = direction > 0
            ? PlayOrder.next(after: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode, userSkip: true)
            : PlayOrder.previous(before: state.currentIndex, count: state.queue.count, repeatMode: state.repeatMode)
        guard let index, state.queue.indices.contains(index) else { return false }
        return state.queue[index].id != state.currentEntry?.id
    }

    private func restoreArtworkDrag() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) { artworkDrag = 0 }
    }

    private func dismissPullGesture() -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($dismissGestureActive) { _, active, _ in active = true }
            .onChanged { sample in
                let dy = sample.translation.height
                let dx = sample.translation.width
                if !dismissDragActive {
                    guard dy > abs(dx) * 1.15, dy > 0 else { return }
                    dismissDragActive = true
                }
                pulled(dy)
            }
            .onEnded { sample in
                guard dismissDragActive else { return }
                dismissDragActive = false
                pullEnded(sample.translation.height, sample.predictedEndTranslation.height)
            }
    }

    private func pulled(_ distance: CGFloat) { dock.hold(offset: distance) }

    private func pullEnded(_ distance: CGFloat, _ predicted: CGFloat) {
        let velocity = (predicted - distance) * 4
        let decision = PlayerDockMotion.pullRelease(
            offset: distance,
            travel: dock.travel,
            releaseVelocity: velocity,
            averageVelocity: velocity
        )
        if decision.closes {
            close(velocity: decision.velocity)
        } else {
            dock.open(velocity: decision.velocity)
        }
    }

    private func close(velocity: CGFloat? = nil) {
        dock.close(velocity: velocity ?? 0)
        router.showsNowPlaying = false
    }

    private func reveal(_ song: Song, album: Bool) {
        if !router.revealSong(song, album: album, source: player.state.currentEntry?.source, library: library) {
            actions.show(PlayerButtonConstants.locationUnavailable)
        }
    }

    private func next() { player.skipNext() }

    private func openLyrics() {
        withAnimation(AppLyricsMotion.animation(reduceMotion: reduceMotion)) {
            router.showsLyrics = true
        }
    }

    @ViewBuilder
    private var toast: some View {
        if let message = actions.message {
            LibraryActionToast(text: message, id: actions.messageID)
                .padding(.bottom, AppNavigationMetrics.effectiveBottomInset(navigationBottomInset) + AppNavigationMetrics.bottomPadding + AppNavigationMetrics.buttonsHeight + LibraryToastMetrics.navigationGap)
        }
    }

    @ViewBuilder
    private func artistAlbumMenu(_ song: Song) -> some View {
        let targetAlbumId: Int64? = {
            if song.albumId != 0, library.album(song.albumId) != nil { return song.albumId }
            if !song.album.isBlank {
                return library.albums.first { $0.title.caseInsensitiveCompare(song.album) == .orderedSame }?.id
            }
            return nil
        }()
        let targetArtistId: Int64? = {
            if song.artistId != 0, library.artist(song.artistId) != nil { return song.artistId }
            if !song.artist.isBlank {
                if let exact = library.artists.first(where: { $0.name.caseInsensitiveCompare(song.artist) == .orderedSame }) {
                    return exact.id
                }
                if let primary = PrimaryArtistExtractor.extractPrimaryArtist(song.artist),
                   let match = library.artists.first(where: { $0.name.caseInsensitiveCompare(primary) == .orderedSame }) {
                    return match.id
                }
            }
            return nil
        }()
        Menu {
            Button {
                if let albumId = targetAlbumId {
                    router.navigateFromPlayer(to: .album(albumId))
                } else {
                    reveal(song, album: true)
                }
            } label: {
                Text(L("Go to Album"))
                if !song.album.isBlank {
                    Text(song.album)
                }
                Image(systemName: "square.stack")
            }

            if targetArtistId != nil || !song.artist.isBlank {
                Button {
                    if let artistId = targetArtistId {
                        router.navigateFromPlayer(to: .artist(artistId))
                    } else {
                        reveal(song, album: false)
                    }
                } label: {
                    Text(L("Go to Artist"))
                    if !song.artist.isBlank {
                        Text(song.artist)
                    }
                    Image(systemName: "music.mic")
                }
            }
        } label: {
            Text(song.artist + PlayerButtonConstants.metadataSeparator + song.album)
                .font(.system(size: PlayerButtonConstants.subtitleSize * PlayerLayoutMetrics.subtitleScale, weight: PlayerButtonConstants.subtitleWeight))
                .lineLimit(1)
                .truncationMode(.tail)
                .multilineTextAlignment(.center)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuOrder(.fixed)
    }

    private func menu(width: CGFloat) -> some View {
        let hasSong = player.state.currentSong != nil
        return Button {
            showsOptionsCard = true
        } label: {
            Image(systemName: PlayerButtonConstants.optionsSymbol)
                .resizable().scaledToFit()
                .frame(width: width * PlayerLayoutMetrics.secondaryIconW, height: width * PlayerLayoutMetrics.secondaryIconW)
                .rotationEffect(.degrees(PlayerButtonConstants.optionsRotation))
                .font(.system(size: PlayerButtonConstants.iconSize, weight: .black))
                .foregroundStyle(playerInk.opacity(showsOptionsCard ? 1 : PlayerButtonConstants.iconOpacity))
                .frame(width: PlayerButtonConstants.touchSize, height: PlayerButtonConstants.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(GeometryReader { proxy in
            Color.clear
                .onAppear { optionsSourceFrame = proxy.frame(in: .global) }
                .onChange(of: proxy.frame(in: .global)) { _, new in optionsSourceFrame = new }
        })
        .accessibilityIdentifier("nowPlayingMenu")
        .disabled(!hasSong)
        .accessibilityLabel(PlayerButtonConstants.optionsLabel)
    }

    private func referenceOptions(_ song: Song, state: PlaybackState, width: CGFloat) -> some View {
        let buttons = settings.nowPlayingButtons
        return ZStack {
            ForEach(0..<NowPlayingActionButton.slotCount, id: \.self) { index in
                secondaryActionButton(buttons[index], song: song, state: state, width: width)
                    .position(x: width * PlayerLayoutMetrics.secondaryCentresW[index], y: 24)
            }
        }
    }

    @ViewBuilder
    private func secondaryActionButton(_ kind: NowPlayingActionButton, song: Song, state: PlaybackState, width: CGFloat) -> some View {
        let iconWidth = width * PlayerLayoutMetrics.secondaryIconW
        switch kind {
        case .favorite:
            PlayerFavoriteButton(songID: song.id, isFavorite: song.isFavorite, iconWidth: width * PlayerLayoutMetrics.heartIconW, ink: playerInk, reduceMotion: reduceMotion) {
                actions.toggleFavorite(song)
            }
        case .share:
            PlayerShareButton(song: song, iconWidth: iconWidth)
        case .more:
            menu(width: width)
        case .shuffle:
            ToggleIcon(systemImage: "shuffle", active: state.shuffleModeEnabled, iconWidth: iconWidth) {
                player.setShuffleModeEnabled(!state.shuffleModeEnabled)
            }
            .accessibilityLabel("Shuffle")
        case .repeatMode:
            ToggleIcon(systemImage: state.repeatMode == .one ? "repeat.1" : "repeat", active: state.repeatMode != .off, iconWidth: iconWidth) {
                player.cycleRepeatMode()
            }
            .accessibilityLabel("Repeat")
        case .lyrics:
            ToggleIcon(systemImage: "quote.bubble", active: router.showsLyrics, iconWidth: iconWidth) {
                openLyrics()
            }
            .accessibilityLabel(L("Lyrics"))
        case .queue:
            ToggleIcon(systemImage: "list.bullet", active: showsQueue, iconWidth: iconWidth) {
                showsQueue = true
            }
            .accessibilityLabel(L("Queue"))
        case .addToPlaylist:
            ToggleIcon(systemImage: "music.note.list", active: false, iconWidth: iconWidth) {
                router.songsForPlaylist = [song]
            }
            .accessibilityLabel(L("Add to playlist"))
        case .visualizer:
            ToggleIcon(systemImage: "waveform", active: showsVisualizer, iconWidth: iconWidth) {
                showsVisualizer = true
            }
            .accessibilityLabel(L("Visualizer"))
        case .bookmarks:
            ToggleIcon(systemImage: "bookmark.square", active: state.abLoop?.enabled == true, iconWidth: iconWidth) {
                showsMarks = true
            }
            .accessibilityLabel(L("Bookmarks & A–B loop"))
        case .musicInfo:
            ToggleIcon(systemImage: "info.circle", active: false, iconWidth: iconWidth) {
                router.songForDetails = song
            }
            .accessibilityLabel(L("Music information"))
        case .goToAlbum:
            ToggleIcon(systemImage: "square.stack", active: false, iconWidth: iconWidth) {
                guard song.albumId != 0, library.album(song.albumId) != nil else { return }
                router.navigateFromPlayer(to: .album(song.albumId))
            }
            .disabled(song.albumId == 0 || library.album(song.albumId) == nil)
            .opacity(song.albumId != 0 && library.album(song.albumId) != nil ? 1 : 0.4)
            .accessibilityLabel(L("Go to album"))
        case .goToArtist:
            ToggleIcon(systemImage: "music.mic", active: false, iconWidth: iconWidth) {
                guard song.artistId != 0, library.artist(song.artistId) != nil else { return }
                router.navigateFromPlayer(to: .artist(song.artistId))
            }
            .disabled(song.artistId == 0 || library.artist(song.artistId) == nil)
            .opacity(song.artistId != 0 && library.artist(song.artistId) != nil ? 1 : 0.4)
            .accessibilityLabel(L("Go to artist"))
        case .audioOutput:
            AirPlayRouteButton(tint: playerInk.opacity(PlayerLayoutMetrics.idleOpacity), activeTint: playerInk, iconWidth: iconWidth)
                .frame(width: 48, height: 48)
                .accessibilityLabel(L("Audio output"))
        case .eqToggle:
            ToggleIcon(systemImage: "slider.vertical.3", active: sound.settings.isEqEnabled, iconWidth: iconWidth) {
                sound.setEqEnabled(!sound.settings.isEqEnabled)
            }
            .accessibilityLabel(L("Equalizer"))
        case .sleepTimer:
            sleepTimerButton(iconWidth: iconWidth)
        }
    }

    private func sleepTimerButton(iconWidth: CGFloat) -> some View {
        let active = player.sleepTimerActive
        return Button {
            showsSleepTimer = true
        } label: {
            Image(systemName: active ? "moon.zzz.fill" : "moon.zzz")
                .resizable().scaledToFit()
                .frame(width: iconWidth, height: iconWidth)
                .foregroundStyle(playerInk.opacity(active || showsSleepTimer ? 1 : PlayerLayoutMetrics.idleOpacity))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Sleep timer"))
    }

    private func controls(_ state: PlaybackState, width: CGFloat) -> some View {
        let playIntent = state.isPlaying || state.status == .buffering
        let inset: CGFloat = 10 // Match the existing waveform's horizontal inset.
        let centres = PlayerLayoutMetrics.transportCentresW
        let scale = PlayerControlPreferences.clamped(buttonScale)
        let outer = width * PlayerLayoutMetrics.outerDiameterW * scale
        let inner = width * PlayerLayoutMetrics.innerDiameterW * scale
        let main = width * PlayerLayoutMetrics.playDiameterW * scale
        // Stable slots keep every centre fixed while the main circle animates in size.
        let slots: [CGFloat] = [outer, inner, main, inner, outer]
        let gaps: [CGFloat] = (0..<4).map { index -> CGFloat in
            let separation: CGFloat = centres[index + 1] - centres[index]
            let radii: CGFloat = (slots[index] + slots[index + 1]) / 2
            return width * separation - radii
        }
        return HStack(spacing: 0) {
            transport("seek.backward", identifier: "nowPlayingRewind", label: "Rewind 10 seconds", size: outer, action: { player.seek(to: max(0, player.currentPositionMs() - 10_000)) })
                .frame(width: outer)
            Spacer(minLength: 0).frame(width: gaps[0])
            transport("backward.fill", identifier: "nowPlayingPreviousTrack", label: "Previous track", size: inner, action: { player.skipToPreviousItem() })
                .frame(width: inner)
            Spacer(minLength: 0).frame(width: gaps[1])
            transport(playIntent ? "pause.fill" : "play.fill", identifier: "nowPlayingPlayPause", label: playIntent ? "Pause" : "Play", size: width * scale * (playIntent ? PlayerLayoutMetrics.pauseDiameterW : PlayerLayoutMetrics.playDiameterW), action: { player.togglePlayPause() })
                .frame(width: main, height: main)
            Spacer(minLength: 0).frame(width: gaps[2])
            transport("forward.fill", identifier: "nowPlayingNextTrack", label: "Next track", size: inner, action: next)
                .frame(width: inner)
            Spacer(minLength: 0).frame(width: gaps[3])
            transport("seek.forward", identifier: "nowPlayingForward", label: "Forward 10 seconds", size: outer, action: { player.seek(to: min(state.durationMs, player.currentPositionMs() + 10_000)) })
                .frame(width: outer)
        }
        .padding(.leading, width * centres[0] - outer / 2 - inset)
        .padding(.trailing, width * (1 - centres[4]) - outer / 2 - inset)
        .frame(width: width - inset * 2, height: main)
        .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.75), value: playIntent)
    }

    private var themedControls: Bool { settings.customTheme != nil || settings.theme == .artwork }

    @AppStorage(PlayerControlPreferences.buttonScaleKey) private var buttonScale = 1.0
    @AppStorage(PlayerControlPreferences.glassButtonsKey) private var glassButtons = false

    private func transport(_ symbol: String, identifier: String, label: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        let isSeek = symbol.hasPrefix("seek.")
        let circleOpacity = settings.playerBackground.buttonOpacity.clamped(0, 1)
        let baseFill: Color = artworkControls?.buttonFill ?? (themedControls ? palette.filledButton : .black)
        let iconColor: Color = glassButtons ? playerInk : circleOpacity < 0.35
            ? (artworkControls?.accentInk ?? playerInk)
            : (artworkControls?.buttonIcon ?? (themedControls ? palette.onFilledButton : .white))
        let circleFill: Color = baseFill.opacity(circleOpacity)
        return Button(action: action) {
            Group {
                if isSeek {
                    HStack(spacing: -2) {
                        ForEach(0..<3) { _ in
                            Image(systemName: symbol == "seek.backward" ? "arrowtriangle.left.fill" : "arrowtriangle.right.fill")
                                .resizable().scaledToFit()
                        }
                    }
                    .frame(width: size * PlayerLayoutMetrics.triangleWidthInCircle, height: size * PlayerLayoutMetrics.triangleWidthInCircle)
                } else if symbol == "backward.fill" || symbol == "forward.fill" {
                    Image(systemName: symbol).resizable().scaledToFit()
                        .frame(width: size * PlayerLayoutMetrics.triangleWidthInCircle, height: size * PlayerLayoutMetrics.triangleWidthInCircle)
                } else {
                    Image(systemName: symbol)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: symbol)
                }
            }
                .font(.system(size: size * 0.43, weight: .black))
                .foregroundStyle(iconColor)
                .frame(width: size, height: size)
                .background { if !glassButtons { Circle().fill(circleFill) } }
                .glassIf(glassButtons, in: Circle(), interactive: true)
                .frame(minWidth: isSeek ? PlayerButtonConstants.seekTouchSize : PlayerButtonConstants.touchSize,
                       minHeight: PlayerButtonConstants.touchSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerTransportPressStyle(reduceMotion: reduceMotion))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityActivationPoint(UnitPoint.center)
        .accessibilityAction { action() }
        .accessibilityIdentifier(identifier)
    }

    private func referenceNavigation(width: CGFloat) -> some View {
        AppNavigationButtons(width: max(width - 2 * AppNavigationMetrics.horizontalInset, 0), inPlayer: true)
            .frame(width: width, height: AppNavigationMetrics.buttonsHeight)
    }

    @ViewBuilder
    private func technicalBadge(song: Song, state: PlaybackState) -> some View {
        let content: (icon: String?, text: String, highlight: Bool) = {
            switch technicalBadgeMode % 5 {
            case 1:
                let out = OutputDiagnostics.current()
                let rateText = out.sampleRateHz.map { MediaFormats.sampleRateText($0).uppercased() } ?? "48 KHZ"
                let portText = out.route.first?.typeName.uppercased() ?? "SYSTEM"
                let prefix = player.engine.bitPerfectEnabled ? "BIT-PERFECT" : "CORE AUDIO 32-BIT"
                return ("hifispeaker", "\(prefix) · \(rateText) · \(portText)", false)
            case 2:
                let total = state.queue.count
                let pos = total > 0 && state.currentIndex >= 0 ? "\(state.currentIndex + 1) / \(total)" : "1 / 1"
                let sourceText = state.currentCollection.map { $0.kind == .album ? song.album : L("Playlist") } ?? L("Songs")
                return ("list.number", "\(sourceText.uppercased()) · \(pos)", false)
            case 3:
                let folder = song.url.deletingLastPathComponent().lastPathComponent
                let file = song.url.lastPathComponent
                let pathText = folder.isEmpty ? file : "\(folder) / \(file)"
                return ("folder", pathText.uppercased(), false)
            case 4:
                if let nextSong = state.nextSong {
                    let label = nextSong.artist.isBlank ? nextSong.title : "\(nextSong.title) — \(nextSong.artist)"
                    return ("forward.end", "\(L("NEXT").uppercased()): \(label.uppercased())", false)
                }
                return ("forward.end", L("LIST FINISHED").uppercased(), false)
            default:
                return (nil, audioSummary(song), false)
            }
        }()

        HStack(spacing: 5) {
            if let icon = content.icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .bold))
            }
            Text(content.text)
                .font(.system(size: 10.5 * PlayerLayoutMetrics.technicalTextScale, weight: .bold))
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(artworkControls?.accentInk.opacity(content.highlight ? 0.92 : 0.80) ?? playerInk)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.4)
            technicalBadgeMode = (technicalBadgeMode + 1) % 5
        }
        .onLongPressGesture {
            showsAudioDetails = true
        }
    }

    private func audioSummary(_ song: Song) -> String {
        [song.sampleRate > 0 ? MediaFormats.sampleRateText(song.sampleRate) : nil,
         song.bitrate > 0 ? MediaFormats.bitrateText(song.bitrate) : nil,
         song.url.pathExtension.uppercased()].compactMap { $0 }.joined(separator: PlayerLayoutMetrics.technicalSeparator).uppercased()
    }

    private func backdrop(_ song: Song?) -> some View {
        ReferencePlayerBackdrop(song: song, artworkDrag: $artworkDrag)
    }

}

private struct PlayerDockControlsMotion: ViewModifier {
    let reduceMotion: Bool
    @Environment(PlayerDock.self) private var dock

    func body(content: Content) -> some View {
        let frame = dock.frame()
        let opacity = reduceMotion ? 1.0 : frame.contentFade
        let slideY: CGFloat = reduceMotion ? 0 : frame.controlsOffsetY
        content
            .offset(y: slideY)
            .opacity(opacity)
    }
}

private struct PlayerDockBackdropFade: ViewModifier {
    let reduceMotion: Bool
    @Environment(PlayerDock.self) private var dock

    func body(content: Content) -> some View {
        let opacity = reduceMotion ? 1.0 : dock.frame().fade
        content.opacity(opacity)
    }
}

/// Now Playing favorite star button delegating to the shared Apple Music 120 Hz star choreography.
private struct PlayerFavoriteButton: View {
    let songID: Int64
    let isFavorite: Bool
    let iconWidth: CGFloat
    let ink: Color
    let reduceMotion: Bool
    let action: () -> Void

    var body: some View {
        AppleMusicFavoriteButton(
            itemID: songID,
            isFavorite: isFavorite,
            iconSize: iconWidth,
            hitSize: 44,
            ink: ink,
            activeInk: ink,
            reduceMotion: reduceMotion,
            action: action
        )
    }
}

/// A toggle in the controls (shuffle, repeat): dimmed when off, highlighted in full ink when on.
private struct ToggleIcon: View {
    let systemImage: String
    let active: Bool
    let iconWidth: CGFloat
    let action: () -> Void
    @Environment(\.playerForegroundInk) private var playerInk
    @Environment(\.playerReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage).resizable().scaledToFit()
                .frame(width: iconWidth, height: iconWidth)
                .font(.system(size: 25, weight: .black))
                .foregroundStyle(playerInk.opacity(active ? 1 : PlayerLayoutMetrics.idleOpacity))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: active)
    }
}

/// Real track waveform with transport controls overlaid and elapsed/duration badges.
private struct ProgressSection<Controls: View>: View {
    let song: Song
    let screenWidth: CGFloat
    var marksRevision: Int = 0
    var controlColors: PlayerBackdropPalette.ControlColors? = nil
    @ViewBuilder let controls: () -> Controls
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.playerReduceMotion) private var reduceMotion
    @Environment(\.playerInMotion) private var playerInMotion
    @AppStorage(PlaybackPreferences.waveformKey) private var waveformMode = PlaybackPreferences.defaultWaveform
    @AppStorage(PlayerControlPreferences.waveformScaleKey) private var waveformScale = 1.0
    @State private var previewMs: Int64?
    @State private var levels: [Float]?
    @State private var levelsSongID: Int64?
    @State private var bookmarks: [Int64] = []

    private var themedBadges: Bool { settings.customTheme != nil || settings.theme == .artwork }

    var body: some View {
        let state = player.state
        let entryID = state.currentEntry?.id
        let duration = max(state.durationMs > 0 ? state.durationMs : song.durationMs, 1)
        GeometryReader { geometry in
            ZStack {
                TimelineView(.animation(minimumInterval: 1.0 / 60,
                                        paused: !state.isPlaying || previewMs != nil || playerInMotion)) { _ in
                    let position = player.displayPositionMs(smoothed: waveformMode == PlayerWaveformMode.scrolling.rawValue)
                    WaveformSeekBar(levels: levelsSongID == song.id ? levels : nil, positionMs: position,
                                    durationMs: duration, bookmarks: bookmarks,
                                    loop: state.abLoop?.songId == song.id ? state.abLoop : nil,
                                    previewMs: $previewMs, onSeek: { target in
                                        guard player.state.currentEntry?.id == entryID else { return }
                                        player.seek(to: target)
                                    }, referenceStyle: true, scrollsWithPlayback: waveformMode == PlayerWaveformMode.scrolling.rawValue,
                                    barHeight: geometry.size.height * PlayerControlPreferences.clamped(waveformScale),
                                    referenceInk: controlColors?.accentInk)
                        .frame(height: geometry.size.height * PlayerControlPreferences.clamped(waveformScale))
                        .id(entryID)
                        .transition(reduceMotion ? .opacity : .modifier(
                            active: WaveformArrival(amount: 0), identity: WaveformArrival(amount: 1)))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: entryID)
                        .overlay(alignment: .bottom) {
                            HStack {
                                timeBadge(previewMs ?? position)
                                    .accessibilityIdentifier("nowPlayingElapsed")
                                Spacer()
                                timeBadge(duration)
                            }
                            .allowsHitTesting(false)
                        }
                }
                // Transport must react to scrub completion even when the waveform clock is paused.
                controls()
                    .zIndex(1)
                    .opacity(previewMs == nil ? 1 : 0)
                    .allowsHitTesting(previewMs == nil)
                    .accessibilityHidden(previewMs != nil)
                    .animation(reduceMotion ? nil : .easeInOut(duration: previewMs == nil ? 0.22 : 0.18), value: previewMs != nil)
            }
        }
        .onChange(of: entryID) { _, _ in previewMs = nil }
        .onChange(of: waveformMode) { _, _ in previewMs = nil }
        .task(id: "\(song.id)|\(marksRevision)") {
            bookmarks = ((try? AppServices.shared.database.bookmarks(songId: song.id)) ?? []).map(\.positionMs)
        }
        .task(id: entryID) {
            levels = nil
            levelsSongID = nil
            previewMs = nil
            let result = await AppServices.shared.waveforms.waveform(song)
            guard !Task.isCancelled, player.state.currentEntry?.id == entryID else { return }
            if case .ready(let loaded) = result {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    levelsSongID = song.id
                    levels = loaded
                }
            }
        }
    }

    private func timeBadge(_ ms: Int64) -> some View {
        let foreground: Color = controlColors?.buttonIcon.opacity(0.88) ?? (themedBadges ? palette.onFilledButton : .white)
        let background: Color = controlColors?.buttonFill.opacity(0.90) ?? (themedBadges ? palette.filledButton : .black)
        return Text(formatDuration(ms))
            .font(.system(size: 14 * PlayerLayoutMetrics.timeTextScale, weight: .bold).monospacedDigit())
            .foregroundStyle(foreground)
            .lineLimit(1).minimumScaleFactor(PlayerLayoutMetrics.timeMinimumScale)
            .frame(width: screenWidth * PlayerLayoutMetrics.timeBadgeW, height: PlayerLayoutMetrics.timeBadgeHeight)
            .background(background, in: Capsule())
    }
}

private struct WaveformArrival: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content.scaleEffect(x: 1, y: 0.08 + amount * 0.92).opacity(Double(amount))
    }
}

/// The cover keeps its full composition in a width-sized slot. Its lower edge
/// dissolves into the original dominant colour, which fills all remaining space.
struct PlayerArtworkBackground<Artwork: View>: View {
    let dominant: Color
    var topInset: CGFloat = 0
    var horizontalInset: CGFloat = 0
    @ViewBuilder var artwork: () -> Artwork

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .top) {
                dominant
                artwork()
                    .frame(width: max(geometry.size.width - horizontalInset * 2, 1),
                           height: max(geometry.size.width - horizontalInset * 2, 1))
                    .shadow(color: .black.opacity(topInset > 0 ? 0.20 : 0), radius: 10, y: 3)
                    .mask {
                        LinearGradient(stops: [.init(color: .white, location: 0),
                                               .init(color: .white, location: 0.72),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .padding(.top, topInset)
                // Keep the artwork itself intact; add depth to the colour extension
                // beneath it, with some of its hue still present at the bottom.
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .clear, location: min(geometry.size.width / max(geometry.size.height, 1) * 0.72, 0.6)),
                                       .init(color: .black.opacity(0.25), location: 0.65),
                                       .init(color: .black.opacity(0.88), location: 1)],
                               startPoint: .top, endPoint: .bottom)
                if topInset > 0 {
                    // Keep white system status text readable even over a white cover.
                    LinearGradient(stops: [.init(color: .black.opacity(0.60), location: 0),
                                           .init(color: .black.opacity(0.60), location: 0.60),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: topInset + 30)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Full-screen editorial lyrics view: full-bleed top artwork smoothly dissolving into a luminous
/// cover-tinted backdrop, compact Title/Artist + Pause seam row, and large focused line-by-line lyrics.
/// Presented in-place over Now Playing with a symmetric two-phase album-color melt so both covers
/// never ghost over each other.
struct ExpandedLyrics: View {
    let previous: () -> Void
    let next: () -> Void
    let onDismiss: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.playerReduceMotion) private var reduceMotion
    @AppStorage(PlayerControlPreferences.buttonScaleKey) private var buttonScale = 1.0
    @AppStorage(PlayerControlPreferences.glassButtonsKey) private var glassButtons = false
    @State private var artworkPalette = ArtworkPaletteState()
    @State private var revealed = false
    @State private var isDismissing = false
    @State private var dragOffset: CGFloat = 0

    private func dismissAnimated() {
        guard !isDismissing else { return }
        isDismissing = true
        withAnimation(AppLyricsMotion.animation(reduceMotion: reduceMotion)) {
            revealed = false
        }
        onDismiss()
    }

    private func lyricsDismissGesture() -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                let dy = value.translation.height
                let dx = value.translation.width
                if dy > 0 && dy > abs(dx) {
                    dragOffset = dy
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) && abs(dx) > 48 {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { dragOffset = 0 }
                    if dx < 0 { next() } else { previous() }
                } else if dy > 65 || value.predictedEndTranslation.height > 180 {
                    dismissAnimated()
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) {
                        dragOffset = 0
                    }
                }
            }
    }

    private func lyricsTransportButton(
        _ symbol: String,
        label: String,
        size: CGFloat,
        circleFill: Color,
        iconColor: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if symbol == "backward.fill" || symbol == "forward.fill" {
                    Image(systemName: symbol)
                        .resizable()
                        .scaledToFit()
                        .frame(
                            width: size * PlayerLayoutMetrics.triangleWidthInCircle,
                            height: size * PlayerLayoutMetrics.triangleWidthInCircle
                        )
                } else {
                    Image(systemName: symbol)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.8), value: symbol)
                }
            }
            .font(.system(size: size * 0.43, weight: .black))
            .foregroundStyle(iconColor)
            .frame(width: size, height: size)
            .background { if !glassButtons { Circle().fill(circleFill) } }
            .glassIf(glassButtons, in: Circle(), interactive: true)
            .contentShape(Circle())
        }
        .buttonStyle(PlayerTransportPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(label)
    }

    var body: some View {
        let state = player.state
        let liveSong = state.currentSong.map { song in
            library.songs.first(where: { $0.id == song.id }) ?? song
        }
        let sampled = artworkPalette.palette(for: liveSong?.url).forScheme(.dark)
        let colors = LyricsColors(sampled)
        let artworkControls: PlayerBackdropPalette.ControlColors? = (liveSong != nil && settings.customTheme == nil)
            ? PlayerBackdropPalette.controlColors(
                for: Color(argb: sampled.artworkDominant),
                style: settings.playerBackground.gradientStyle,
                scheme: .dark,
                colorStyle: settings.playerBackground.controlColorStyle
            )
            : nil
        let themedControls = settings.customTheme != nil || settings.theme == .artwork
        let circleOpacity = settings.playerBackground.buttonOpacity.clamped(0, 1)
        let baseFill: Color = artworkControls?.buttonFill ?? (themedControls ? palette.filledButton : .black)
        let circleFill: Color = baseFill.opacity(circleOpacity)
        let iconColor: Color = glassButtons ? .white : (circleOpacity < 0.35
            ? (artworkControls?.accentInk ?? .white)
            : (artworkControls?.buttonIcon ?? (themedControls ? palette.onFilledButton : .white)))
        let scale = PlayerControlPreferences.clamped(buttonScale)
        let controlSize = 44 * min(max(scale, 0.85), 1.15)
        let playIntent = state.isPlaying || state.status == .buffering
        let dismissProgress = min(max(dragOffset / 240.0, 0.0), 1.0)
        let foregroundAlpha = revealed ? max(0.0, 1.0 - dismissProgress * 1.45) : 0.0
        let backdropAlpha = max(0.0, 1.0 - max(0.0, dismissProgress - 0.08) * 1.15)
        let heroScale: CGFloat = reduceMotion ? 1.0 : (revealed ? (1.0 + dismissProgress * 0.015) : 0.975)
        let lyricsOffsetY: CGFloat = reduceMotion ? 0 : ((revealed ? 0 : 34) + dragOffset * 0.42)
        let lyricsScale: CGFloat = reduceMotion ? 1.0 : (revealed ? 1.0 : 0.98)
        let titleOffsetX: CGFloat = reduceMotion ? 0 : (revealed ? 0 : 24)
        let titleOffsetY: CGFloat = reduceMotion ? 0 : ((revealed ? 0 : -34) + dragOffset * 0.48)
        let controlsOffsetX: CGFloat = reduceMotion ? 0 : (revealed ? 0 : 16)
        let controlsOffsetY: CGFloat = reduceMotion ? 0 : ((revealed ? 0 : 20) + dragOffset * 0.48)
        let controlsScale: CGFloat = reduceMotion ? 1.0 : (revealed ? 1.0 : 0.88)

        GeometryReader { geo in
            let width = geo.size.width
            let topInset = geo.safeAreaInsets.top
            let bottomInset = geo.safeAreaInsets.bottom
            let totalHeight = geo.size.height + topInset + bottomInset
            let heroTotalHeight = totalHeight * 0.62
            let seamSpacerHeight = max(totalHeight * 0.38 - topInset, 110)

            ZStack(alignment: .top) {
                // Phase 1: Pinned ambient album-tinted backdrop (shares position with Play Now, never detaches on drag).
                ZStack {
                    Color(argb: sampled.artworkDominant)
                    LinearGradient(colors: colors.gradient, startPoint: .top, endPoint: .bottom)
                        .opacity(0.92)
                    if let song = liveSong {
                        SongArtworkView(url: song.url, maxPixels: 600)
                            .frame(width: width, height: totalHeight)
                            .scaleEffect(1.38)
                            .saturation(1.15)
                            .blur(radius: 34)
                            .opacity(0.60)
                            .frame(width: width, height: totalHeight)
                            .clipped()
                    }
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.08), location: 0.00),
                            .init(color: Color.black.opacity(0.20), location: 0.52),
                            .init(color: Color.black.opacity(0.38), location: 1.00),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(width: width, height: totalHeight)
                .clipped()
                .opacity(backdropAlpha)
                .ignoresSafeArea()

                // Phase 2: Pinned full-bleed top hero artwork dissolving cleanly back into Play Now's cover.
                ZStack(alignment: .top) {
                    if let song = liveSong {
                        SongArtworkView(url: song.url, maxPixels: 800)
                            .frame(width: width, height: heroTotalHeight)
                            .clipped()
                            .mask(
                                LinearGradient(
                                    stops: [
                                        .init(color: .white, location: 0.00),
                                        .init(color: .white, location: 0.36),
                                        .init(color: .white.opacity(0.92), location: 0.48),
                                        .init(color: .white.opacity(0.72), location: 0.60),
                                        .init(color: .white.opacity(0.45), location: 0.72),
                                        .init(color: .white.opacity(0.20), location: 0.84),
                                        .init(color: .white.opacity(0.06), location: 0.93),
                                        .init(color: .clear, location: 1.00),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .frame(width: width, height: heroTotalHeight)
                            .clipped()
                            .overlay {
                                LinearGradient(
                                    stops: [
                                        .init(color: .clear, location: 0.00),
                                        .init(color: Color.black.opacity(0.28), location: 0.30),
                                        .init(color: Color.black.opacity(0.56), location: 0.56),
                                        .init(color: Color.black.opacity(0.42), location: 1.00),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .allowsHitTesting(false)
                            }
                            .scaleEffect(heroScale, anchor: .top)
                            .opacity(backdropAlpha)
                            .ignoresSafeArea(edges: .top)
                            .contentShape(Rectangle())
                            .gesture(lyricsDismissGesture())
                    }

                    // Foreground layout: lyrics rising smoothly from the feathered seam, Title/Artist gliding from
                    // Play Now's center into bottom-left, and controls expanding into bottom-right.
                    ZStack(alignment: .top) {
                        VStack(spacing: 0) {
                            Color.clear
                                .frame(height: seamSpacerHeight)
                                .allowsHitTesting(false)

                            if let song = liveSong {
                                LyricsPanel(song: song, immersive: true)
                                    .environment(\.colorScheme, .dark)
                                    .environment(\.palette, .artwork(sampled, scheme: .dark))
                                    .frame(width: width)
                                    .frame(maxHeight: .infinity)
                                    .padding(.bottom, 74)
                                    .offset(y: lyricsOffsetY)
                                    .scaleEffect(lyricsScale, anchor: .center)
                                    .opacity(foregroundAlpha)
                            } else {
                                Spacer()
                            }
                        }

                        // Bottom bar: Artist/Title options menu on bottom-left + PlayNow-styled vertical controls on bottom-right.
                        VStack {
                            Spacer()
                            HStack(alignment: .bottom, spacing: 14) {
                                if let song = liveSong {
                                    LyricsOptionsMenu(song: song, onClose: dismissAnimated) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(song.artist)
                                                .font(.system(size: 13, weight: .regular))
                                                .foregroundStyle(Color.white.opacity(0.78))
                                                .shadow(color: .black.opacity(0.28), radius: 4, y: 1)
                                                .lineLimit(1)
                                            Text(song.title)
                                                .font(.system(size: 17, weight: .bold))
                                                .foregroundStyle(.white)
                                                .shadow(color: .black.opacity(0.32), radius: 6, y: 1)
                                                .lineLimit(1)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 4)
                                        .contentShape(Rectangle())
                                    }
                                    .offset(x: titleOffsetX, y: titleOffsetY)
                                    .opacity(foregroundAlpha)
                                } else {
                                    Spacer()
                                }

                                VStack(spacing: 10) {
                                    Button {
                                        settings.lyricsTranslationEnabled.toggle()
                                    } label: {
                                        Text("文A")
                                            .font(.system(size: controlSize * 0.34, weight: .bold))
                                            .foregroundStyle(iconColor.opacity(settings.lyricsTranslationEnabled ? 1.0 : 0.45))
                                            .frame(width: controlSize, height: controlSize)
                                            .background { if !glassButtons { Circle().fill(circleFill) } }
                                            .glassIf(glassButtons, in: Circle(), interactive: true)
                                            .contentShape(Circle())
                                    }
                                    .buttonStyle(PlayerTransportPressStyle(reduceMotion: reduceMotion))
                                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: settings.lyricsTranslationEnabled)
                                    .accessibilityLabel(L("Translate lyrics"))

                                    if let song = liveSong {
                                        ExpandedLyricsFavoriteButton(
                                            songID: song.id,
                                            isFavorite: song.isFavorite,
                                            size: controlSize,
                                            circleFill: circleFill,
                                            iconColor: iconColor,
                                            glassButtons: glassButtons,
                                            reduceMotion: reduceMotion
                                        ) {
                                            actions.toggleFavorite(song)
                                        }
                                    }

                                    lyricsTransportButton(
                                        "backward.fill",
                                        label: L("Previous"),
                                        size: controlSize,
                                        circleFill: circleFill,
                                        iconColor: iconColor,
                                        action: previous
                                    )

                                    lyricsTransportButton(
                                        playIntent ? "pause.fill" : "play.fill",
                                        label: playIntent ? L("Pause") : L("Play"),
                                        size: controlSize,
                                        circleFill: circleFill,
                                        iconColor: iconColor,
                                        action: { player.togglePlayPause() }
                                    )

                                    lyricsTransportButton(
                                        "forward.fill",
                                        label: L("Next"),
                                        size: controlSize,
                                        circleFill: circleFill,
                                        iconColor: iconColor,
                                        action: next
                                    )
                                }
                                .offset(x: controlsOffsetX, y: controlsOffsetY)
                                .scaleEffect(controlsScale, anchor: .bottomTrailing)
                                .opacity(foregroundAlpha)
                            }
                            .padding(.leading, 24)
                            .padding(.trailing, 18)
                            .padding(.bottom, 16)
                            .simultaneousGesture(lyricsDismissGesture())
                        }
                    }
                    .frame(width: width, height: geo.size.height, alignment: .top)
                }
                .frame(width: width, height: geo.size.height, alignment: .top)
            }
            .frame(width: width, height: geo.size.height, alignment: .top)
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !revealed else { return }
            withAnimation(AppLyricsMotion.animation(reduceMotion: reduceMotion)) {
                revealed = true
            }
        }
        .task(id: state.currentSong?.url) {
            guard let url = state.currentSong?.url else { return }
            let revision = ArtworkLoader.shared.revision(for: url.path)
            let next = await LyricsPaletteCache.shared.palette(for: url)
            guard !Task.isCancelled else { return }
            artworkPalette.set(next, for: url, revision: revision)
        }
    }
}

private struct ExpandedLyricsFavoriteButton: View {
    let songID: Int64
    let isFavorite: Bool
    let size: CGFloat
    let circleFill: Color
    let iconColor: Color
    let glassButtons: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @State private var optimisticFavorite: Bool?
    @State private var addPulse = 0
    @State private var removePulse = 0

    private var displayedFavorite: Bool { optimisticFavorite ?? isFavorite }

    var body: some View {
        let active = displayedFavorite
        Button {
            let nextState = !active
            optimisticFavorite = nextState
            if nextState {
                addPulse += 1
                FavoriteHaptics.playAdd()
            } else {
                removePulse += 1
                FavoriteHaptics.playRemove()
            }
            action()
        } label: {
            Color.clear
                .frame(width: size, height: size)
                .overlay {
                    FavoriteStarIcon(
                        isFavorite: active,
                        size: size * 0.46,
                        ink: iconColor,
                        activeInk: iconColor,
                        reduceMotion: reduceMotion,
                        addPulse: addPulse,
                        removePulse: removePulse
                    )
                }
                .background { if !glassButtons { Circle().fill(circleFill) } }
                .glassIf(glassButtons, in: Circle(), interactive: true)
                .contentShape(Circle())
        }
        .buttonStyle(PlayerTransportPressStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(active ? L("Remove from favorites") : L("Add to favorites"))
        .onChange(of: songID) { _, _ in optimisticFavorite = nil }
        .onChange(of: isFavorite) { _, actual in
            if optimisticFavorite == actual { optimisticFavorite = nil }
        }
    }
}

/// The queue and what has played this session: reorder, remove (with undo), shuffle upcoming,
/// save as a playlist, play a history entry again.
struct QueueSheet: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var savingName = ""
    @State private var saving = false
    @State private var feedback: String?
    @State private var feedbackID = UUID()

    var body: some View {
        let state = player.state
        NavigationStack {
            VStack(spacing: 0) {
                Picker(L("Page"), selection: $page) {
                    Text(L("Queue (%d)", state.queue.count)).tag(0)
                    Text(L("History")).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.gutter)
                .padding(.vertical, Spacing.sm)
                if page == 0 { queue(state) } else { history(state) }
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(page == 0 ? L("Queue") : L("History"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("Done")) { dismiss() } }
                if page == 0 {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button { if !player.shuffleUpcoming() { showFeedback(L("Fewer than two songs are coming up")) } } label: {
                                Label(L("Shuffle upcoming"), systemImage: "shuffle")
                            }
                            Button { saving = true } label: { Label(L("Save as playlist"), systemImage: "square.and.arrow.down") }
                            Button { showFeedback(player.undoQueueRemoval() ? L("Removal undone") : L("Nothing to undo")) } label: {
                                Label(L("Undo removal"), systemImage: "arrow.uturn.backward")
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
            .alert(L("Save queue as playlist"), isPresented: $saving) {
                TextField(L("Name"), text: $savingName)
                Button(L("Cancel"), role: .cancel) {}
                Button(L("Save")) {
                    actions.createPlaylist(savingName, songs: player.state.queue.map(\.song))
                    savingName = ""
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let feedback { Toast(text: feedback).padding(.horizontal, Spacing.gutter).padding(.bottom, Spacing.md).allowsHitTesting(false) }
        }
        .task(id: feedbackID) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            feedback = nil
        }
        .presentationDetents([.medium, .large])
    }

    private func showFeedback(_ text: String) { feedback = text; feedbackID = UUID() }

    private func queue(_ state: PlaybackState) -> some View {
        List {
            if state.queue.isEmpty {
                Text(L("No track playing")).foregroundStyle(palette.onSurfaceVariant)
                    .listRowBackground(palette.background)
            }
            ForEach(Array(state.queue.enumerated()), id: \.element.id) { index, entry in
                Button { player.skipToQueueItem(index) } label: {
                    row(entry.song, highlighted: index == state.currentIndex)
                }
                .buttonStyle(.plain)
                .opacity(index < state.currentIndex ? 0.55 : 1)
                .listRowBackground(palette.background)
            }
            .onDelete { offsets in offsets.sorted(by: >).forEach { player.removeFromQueue($0) } }
            .onMove { source, destination in
                guard let from = source.first else { return }
                player.reorder(from: from, to: destination > from ? destination - 1 : destination)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }

    private func history(_ state: PlaybackState) -> some View {
        List {
            if state.history.isEmpty {
                Text("Songs you play this session show up here.").foregroundStyle(palette.onSurfaceVariant)
                    .listRowBackground(palette.background)
            }
            ForEach(state.history) { entry in
                HStack {
                    row(entry.song, highlighted: false)
                    Button { player.playFromHistory(entry.entryId) } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Play \(entry.song.title) again")
                }
                .listRowBackground(palette.background)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ song: Song, highlighted: Bool) -> some View {
        HStack(spacing: Spacing.md) {
            SongArtworkView(song: song, maxPixels: 132)
                .frame(width: ArtworkSize.compact, height: ArtworkSize.compact)
                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.subheadline.weight(.semibold)).foregroundStyle(highlighted ? palette.primary : palette.onSurface).lineLimit(1)
                Text(song.artist).font(.caption).foregroundStyle(palette.onSurfaceVariant).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

/// Native iOS audio output / AirPlay route picker styled to match Now Playing's secondary icons.
private struct AirPlayRouteButton: UIViewRepresentable {
    let tint: Color
    let activeTint: Color
    let iconWidth: CGFloat

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.backgroundColor = .clear
        picker.prioritizesVideoDevices = false
        picker.tintColor = UIColor(tint)
        picker.activeTintColor = UIColor(activeTint)
        return picker
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = UIColor(tint)
        view.activeTintColor = UIColor(activeTint)
    }
}
