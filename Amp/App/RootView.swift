import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Persistent section stacks, full player and tools share the same bottom navigation.
struct RootView: View {
    @State private var whatsNewTag: String?
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(SoundStore.self) private var sound
    @Environment(TransitionSettingsStore.self) private var transitions
    @Environment(FixTagsStore.self) private var fixTags
    @Environment(WifiTransferStore.self) private var transfer
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var themeScheme
    @Environment(\.playerReduceMotion) private var reduceMotion
    @State private var releases: ReleaseChecker
    @State private var chrome = LibraryChromeState()
    @State private var playerMotion = PlayerDragState()
    @State private var dock = PlayerDock()
    @State private var artworkFrames = PlayerArtworkFrames()
    @State private var visualBudget = VisualWorkBudget.current
    @Namespace private var homeZoomNamespace
    init(releases: ReleaseChecker = .shared) {
        _releases = State(initialValue: releases)
    }

    private var canPresentUpdate: Bool {
        scenePhase == .active && settings.introductionCompleted
            && (router.section == .home || router.section == .library)
            && !router.showsNowPlaying && !router.showsSearch && router.presentedTool == nil
            && !router.showsAddMusic && !router.showsImporter && !router.showsNewPlaylist && !library.isShowingError
            && router.songsForPlaylist == nil && router.songForDetails == nil
            && router.songForTagEdit == nil && router.songToShare == nil
    }

    var body: some View {
        routedContent
        .onAppear {
            library.startWatchingMusicFolder()
            library.syncExternalChanges()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            // A short release request may finish across transient inactive states;
            // cancelling the polling timer must not cancel discovery or lose its prompt.
            Task { await releases.checkOnOpen() }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(ReleaseChecker.foregroundInterval)) }
                catch { return }
                Task { await releases.checkInForeground() }
            }
        }
        .task(id: canPresentUpdate) {
            if canPresentUpdate { Task { await releases.checkInForeground() } }
        }
        .onChange(of: scenePhase) { oldPhase, phase in
            if phase == .active, oldPhase == .background {
                library.startWatchingMusicFolder()
                library.syncExternalChanges()
            }
            if phase == .background {
                library.stopWatchingMusicFolder()
                transfer.stop(.backgrounded)
                player.persistNow()
                sound.persistNow()
                settings.persistNow()
                transitions.persistNow()
            }
        }
    }

    /// Keep the long modifier chain in independently checked expressions. No view hierarchy,
    /// safe-area metric or animation is changed by these computation boundaries.
    @ViewBuilder private var presentationContent: some View {
        ZStack(alignment: .bottom) {
            palette.background.ignoresSafeArea()
            ZStack(alignment: .bottom) {
                sectionStack(router.section)
                    .id(router.section)
                    .allowsHitTesting(!router.showsNowPlaying && router.presentedTool == nil)
                    .accessibilityHidden(router.showsNowPlaying || router.presentedTool != nil)
                if router.presentedTool == nil {
                    AppBottomBar(showsButtons: false).zIndex(2)
                        .allowsHitTesting(!router.showsNowPlaying)
                        .accessibilityHidden(router.showsNowPlaying)
                }
                if let message = actions.message, !router.showsNowPlaying {
                    LibraryChromeToast(text: message, id: actions.messageID, hasSong: player.state.currentSong != nil)
                        .zIndex(2)
                }
            }
        }
        .overlay {
            GeometryReader { geometry in
                ZStack {
                    if dock.isPresented && router.presentedTool == nil {
                        PlayerDockOverlay(
                            screenSize: geometry.size,
                            playerMotion: playerMotion,
                            artworkFrames: artworkFrames
                        )
                    }
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .onChange(of: geometry.size, initial: true) { _, size in
                    dock.travel = size.height
                    if artworkFrames.expanded.width == 0, size.width > 0, size.height > 0 {
                        let coverH = PlayerArtworkComposition.artworkHeight(in: size)
                        let imageSize = player.state.currentSong.flatMap {
                            ArtworkLoader.shared.cachedImage(for: $0.url, maxPixels: 800, fallbackSizes: [600, 500, 320, 150, 144, 120])?.size
                        } ?? CGSize(width: 1, height: 1)
                        let fallbackRect = PlayerArtworkComposition.playerFrame(
                            image: imageSize,
                            viewport: CGSize(width: size.width, height: coverH)
                        )
                        artworkFrames.collect(PlayerArtworkFrames(expanded: fallbackRect), isMoving: false, isReady: false)
                    }
                }
                .onChange(of: player.state.currentSong?.url, initial: true) { _, url in
                    if let url {
                        Task.detached(priority: .userInitiated) {
                            async let artwork = ArtworkLoader.shared.image(for: url, maxPixels: 800)
                            async let palette = LyricsPaletteCache.shared.palette(for: url)
                            _ = await (artwork, palette)
                        }
                    }
                    guard !dock.isMoving, geometry.size.width > 0, geometry.size.height > 0 else { return }
                    let coverH = PlayerArtworkComposition.artworkHeight(in: geometry.size)
                    let imageSize = url.flatMap {
                        ArtworkLoader.shared.cachedImage(for: $0, maxPixels: 800, fallbackSizes: [600, 500, 320, 150, 144, 120])?.size
                    } ?? CGSize(width: 1, height: 1)
                    let rect = PlayerArtworkComposition.playerFrame(
                        image: imageSize,
                        viewport: CGSize(width: geometry.size.width, height: coverH)
                    )
                    artworkFrames.collect(PlayerArtworkFrames(expanded: rect), isMoving: false, isReady: false)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(router.showsNowPlaying && router.presentedTool == nil)
        }
        .overlay {
            if let tool = router.presentedTool { toolScreen(tool).transition(.opacity) }
        }
        .overlay(alignment: .bottom) { AppFixedNavigation() }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                PersistenceWarning()
                if library.importProgress != nil || library.importNotice != nil {
                    ImportStatusPill(progress: library.importProgress, notice: library.importNotice)
                        .padding(.horizontal, Spacing.gutter)
                        .padding(.top, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: library.importProgress != nil)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86), value: library.importNotice?.id)
        }
        .overlay {
            if router.showsLyrics && router.showsNowPlaying && router.presentedTool == nil {
                ExpandedLyrics(
                    previous: { player.skipPrevious() },
                    next: { player.skipNext() },
                    onDismiss: {
                        withAnimation(AppLyricsMotion.animation(reduceMotion: reduceMotion)) {
                            router.showsLyrics = false
                        }
                    }
                )
                .transition(.opacity)
                .zIndex(5)
            }
        }
        .animation(AppLyricsMotion.animation(reduceMotion: reduceMotion), value: router.showsLyrics)
        .animation(reduceMotion ? nil : .easeInOut(duration: AppNavigationMetrics.duration), value: router.presentedTool)
        .animation(reduceMotion ? .linear(duration: 0.12) : .easeInOut(duration: 0.28), value: router.section)
        .coordinateSpace(name: PlayerArtworkSpace.root)
        .onPreferenceChange(PlayerArtworkFrameKey.self) { next in
            var updated = artworkFrames
            updated.collect(next, isMoving: dock.isMoving,
                            isReady: artworkFrames.expanded.width > 0)
            if updated != artworkFrames {
                artworkFrames = updated
                dock.layoutDidChange()
            }
        }
        .onChange(of: router.showsNowPlaying, initial: true) { _, shown in
            dock.reduceMotionProvider = { reduceMotion }
            dock.onDismissComplete = {
                if router.showsNowPlaying { router.showsNowPlaying = false }
            }
            if shown {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                dock.open()
            } else {
                if router.showsLyrics { router.showsLyrics = false }
                dock.close()
            }
            let ready = shown && (!dock.isPresented || dock.fraction >= 0.72 || reduceMotion)
            if router.playerStatusBarReady != ready { router.playerStatusBarReady = ready }
        }
        .onChange(of: dock.fraction) { _, fraction in
            let ready = router.showsNowPlaying && (fraction >= 0.72 || reduceMotion)
            if router.playerStatusBarReady != ready { router.playerStatusBarReady = ready }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: actions.message)

    }

    private var themedPresentation: some View {
        presentationContent
        .environment(chrome)
        .environment(playerMotion)
        .environment(dock)
        .environment(\.playerArtworkFrames, artworkFrames)
        .environment(\.appNavigationIsShared, true)
        .environment(\.playerArtworkPresent, router.playerHasArtwork)
        .modifier(AppNavigationSafeArea())
        .environment(\.visualWorkBudget, visualBudget)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in visualBudget = .current }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in visualBudget = .current }
        .onChange(of: router.section) { _, _ in chrome.expand(reduceMotion: reduceMotion) }
        .onChange(of: router.showsSearch) { _, _ in chrome.expand(reduceMotion: reduceMotion) }
        .onChange(of: router.paths[router.section]?.count) { _, _ in chrome.expand(reduceMotion: reduceMotion) }

    }

    @ViewBuilder private var routedContent: some View {
        @Bindable var router = router
        @Bindable var library = library
        themedPresentation
        .routerSheets(active: !router.showsNowPlaying || router.presentedTool != nil)
        .sheet(isPresented: $router.showsAddMusic) {
            AddMusicSheet().preferredColorScheme(themeScheme)
        }
        .alert("New playlist", isPresented: $router.showsNewPlaylist) { NewPlaylistAlert() }
        .nativeFileImporter(isPresented: $router.showsImporter, allowedContentTypes: SystemDocumentPicker.audioContentTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): library.importFiles(urls)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { library.report(L("Couldn't import files: %@", error.localizedDescription)) }
            }
        }
        .alert("Something went wrong", isPresented: $library.isShowingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.errorMessage ?? "")
        }
        .fullScreenCover(isPresented: Binding(get: { !settings.introductionCompleted }, set: { if !$0 { settings.introductionCompleted = true } })) {
            IntroductionView(firstLaunch: true).preferredColorScheme(themeScheme)
        }
        .onChange(of: fixTags.isRunning) { wasRunning, running in
            guard wasRunning, !running, !fixTags.inPlaceScope.isEmpty else { return }
            let items = fixTags.queue.filter { fixTags.inPlaceScope.contains($0.id) }
            let fixed = items.filter { $0.status == .done }.count
            let review = items.filter { $0.status != .done && $0.status != .unchanged }.count
            actions.show("Tag repair: \(fixed) fixed, \(review) need review. Results are available on the collection page.")
        }
        .onChange(of: library.importSummary) { _, summary in if let summary { actions.show(summary) } }
        .onChange(of: library.contentRevision) { _, _ in player.refreshLibrarySongs(library.songs) }
        .onChange(of: player.playbackError) { _, message in if let message { actions.show(message) } }
        .sheet(item: Binding(get: {
            canPresentUpdate ? releases.prompt : nil
        }, set: { if $0 == nil && canPresentUpdate { releases.dismissPrompt() } })) { release in
            AppUpdatePrompt(release: release, checker: releases)
                .preferredColorScheme(themeScheme)
                .onAppear { releases.promptDidAppear(release) }
        }
        .sheet(item: Binding(get: {
            settings.introductionCompleted && releases.prompt == nil && !router.showsNowPlaying ? whatsNewTag.map { WhatsNewItem(tag: $0) } : nil
        }, set: { if $0 == nil, let tag = whatsNewTag { WhatsNewNotes.markSeen(tag); whatsNewTag = nil } })) { item in
            WhatsNewSheet(tag: item.tag) { WhatsNewNotes.markSeen(item.tag); whatsNewTag = nil }
                .preferredColorScheme(themeScheme)
        }
        .task { whatsNewTag = WhatsNewNotes.pending(installed: AppBuildVersion.release(in: Bundle.main.infoDictionary ?? [:])) }

    }

    private func sectionStack(_ section: LibrarySection) -> some View {
        NavigationStack(path: router.binding(for: section)) {
            sectionRoot(section)
                .foregroundStyle(palette.onSurface)
                .background(palette.background.ignoresSafeArea())
                .modifier(AdaptiveNavigationBarGlass())
                .navigationTitle(L(section.label))
                .navigationDestination(for: Route.self) { route in destination(route) }
                .safeAreaInset(edge: .bottom) { Color.clear.frame(height: chromeHeight) }
        }
        .environment(\.artworkSection, section)
        .environment(\.homeZoomNamespace, section == .home ? homeZoomNamespace : nil)
    }

    @ViewBuilder
    private func sectionRoot(_ section: LibrarySection) -> some View {
        switch section {
        case .home: HomeView()
        case .library: LibraryOverviewView()
        case .settings: SettingsView()
        case .search: SearchView()
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        Group {
            switch route {
            case .album(let id): AlbumDetailView(albumId: id).id(id)
            case .artist(let id): ArtistDetailView(artistId: id).id(id)
            case .playlist(let id): PlaylistDetailView(playlistId: id).id(id)
            case .radio(let seed): RadioStationView(seed: seed)
            case .shelf(let shelf): LibraryShelfView(shelf: shelf)
            case .homeCollection(let kind):
                HomeMixDetailView(destination: kind)
                    .modifier(HomeZoomDestinationModifier(kind: kind, namespace: homeZoomNamespace))
            case .allSongs: AllSongsView().id(router.allSongsRevealID).navigationBarBackButtonHidden().toolbar { categoryBack }
            case .category(let category):
                Group {
                    switch category {
                    case .songs, .mostPlayed, .recentlyPlayed, .recentlyAdded, .favorites, .topRated, .lowRated, .long:
                        AllSongsView(category: category)
                    case .foldersHierarchy:
                        FolderHierarchyView()
                    case .streams:
                        StreamsView()
                    case .queue:
                        LibraryQueueView()
                    case .bookmarks:
                        LibraryBookmarksView()
                    default:
                        EntityCategoryView(category: category)
                    }
                }.navigationBarBackButtonHidden().toolbar { categoryBack }
            case .songFolder(let path): AllSongsView(folderPath: path)
            case .folderHierarchy(let path): FolderHierarchyView(folderPath: path)
            case .genreSongs(let genre): AllSongsView(genreFilter: genre)
            case .yearSongs(let year): AllSongsView(yearFilter: year)
            case .composerSongs(let composer): AllSongsView(composerFilter: composer)
            case .tool(let tool): ToolView(tool: tool).tracksLibraryScrolling(usesUIKit: true)
            case .settingsPage(let page): SettingsDestinationView(page: page).tracksLibraryScrolling(usesUIKit: true)
            case .transitionStudio(let collection): TransitionStudioView(collection: collection).tracksLibraryScrolling(usesUIKit: true)
            }
        }
        .foregroundStyle(palette.onSurface)
        .background(palette.background.ignoresSafeArea())
        .modifier(AdaptiveNavigationBarGlass())
        .modifier(DestinationNavigationVisibility(route: route))
        .safeAreaInset(edge: .bottom) { Color.clear.frame(height: router.presentedTool == nil ? chromeHeight : 0) }
    }

    @ToolbarContentBuilder private var categoryBack: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { router.activate(.library) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
            }
            .buttonBorderShape(.circle)
            .accessibilityLabel("Back to Library")
        }
    }

    private var chromeHeight: CGFloat { AppNavigationMetrics.reservedHeight }

    private func toolScreen(_ tool: Tool) -> some View {
        @Bindable var router = router
        return NavigationStack(path: $router.toolPath) {
            ToolView(tool: tool)
                .navigationDestination(for: Route.self) { route in
                    destination(route).toolbar { closeTool }
                }
                .toolbar { closeTool }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { AppBottomBar(showsButtons: false) }
        .background(palette.background.ignoresSafeArea())
    }

    @ToolbarContentBuilder private var closeTool: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button { router.presentedTool = nil } label: { Image(systemName: "xmark") }
                .buttonBorderShape(.circle)
                .accessibilityLabel("Close tool").accessibilityIdentifier("closeTool")
        }
    }

}

/// Category lists animate their own search bar visibility. Other destinations must
/// restore navigation chrome when they are pushed from the global Search screen.
private struct DestinationNavigationVisibility: ViewModifier {
    let route: Route

    @ViewBuilder func body(content: Content) -> some View {
        switch route {
        case .allSongs, .category, .songFolder, .genreSongs, .yearSongs, .composerSongs, .folderHierarchy:
            content
        default:
            content.toolbar(.visible, for: .navigationBar)
        }
    }
}

/// Sleek floating Liquid Glass status pill shown at the top while importing songs
/// and briefly confirming when they are live in Home and Library.
private struct ImportStatusPill: View {
    let progress: ScanProgress?
    let notice: LibraryStore.ImportNotice?
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            if let progress {
                let done = max(progress.scanned, 0)
                let total = max(progress.total, 1)
                ProgressView()
                    .progressViewStyle(.circular)
                    .controlSize(.small)
                    .tint(Color(red: 1.0, green: 0.72, blue: 0.16))
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text(total == 1
                        ? L("Importing %d of %d Song", min(done, total), total)
                        : L("Importing %d of %d Songs", min(done, total), total))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.onSurface)
                        .lineLimit(1)
                    if let currentTitle = progress.currentTitle, !currentTitle.isEmpty {
                        Text(currentTitle)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(palette.onSurfaceVariant)
                            .lineLimit(1)
                    }
                }
            } else if let notice {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Color(red: 0.18, green: 0.78, blue: 0.35))
                Text(notice.addedCount == 1
                    ? L("Added 1 Song")
                    : L("Added %d Songs", notice.addedCount))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.onSurface)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            if !settings.glassEnabled {
                Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.86) : Color.white.opacity(0.94))
            }
        }
        .glassCapsule(enabled: settings.glassEnabled)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.12), radius: 14, y: 6)
    }
}

/// Only this small overlay observes the animated chrome height, not the library screen tree.
private struct LibraryChromeToast: View {
    let text: String
    let id: UUID
    let hasSong: Bool
    @Environment(LibraryChromeState.self) private var chrome

    var body: some View {
        let bottomPad = AppNavigationMetrics.reservedHeight + (AppNavigationMetrics.compactReservedHeight - AppNavigationMetrics.reservedHeight) * chrome.compactLevel
        LibraryActionToast(text: text, id: id)
            .padding(.bottom, bottomPad)
    }
}

extension View {
    /// The song sheets anyone can ask the router for, presented by whichever screen is on top
    /// ([active]): the root, or Now Playing over it (a sheet from the root would open behind it).
    func routerSheets(active: Bool) -> some View { modifier(RouterSheets(active: active)) }
}

private struct RouterSheets: ViewModifier {
    @Environment(LibraryActions.self) private var actions
    let active: Bool
    @Environment(AppRouter.self) private var router
    @Environment(\.colorScheme) private var themeScheme

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete from device?", isPresented: Binding(
                get: { active && actions.songPendingDeletion != nil },
                set: { if active && !$0 { actions.songPendingDeletion = nil } }
            ), titleVisibility: .visible, presenting: actions.songPendingDeletion) { song in
                Button("Delete from device", role: .destructive) { actions.deleteFromDevice(song) }
                Button("Cancel", role: .cancel) {}
            } message: { song in
                Text("Permanently delete “\(song.title)” from amp's folder in Files, the library and playlists? This cannot be undone. Separate copies elsewhere are not deleted.")
            }
            .sheet(item: Binding(get: { active ? router.songsForPlaylist.map(SongBatch.init) : nil }, set: { router.songsForPlaylist = $0?.songs })) { batch in
                AddToPlaylistSheet(songs: batch.songs).preferredColorScheme(themeScheme)
            }
            .sheet(item: Binding(get: { active ? router.songForDetails : nil }, set: { router.songForDetails = $0 })) { song in
                SongDetailsSheet(song: song).preferredColorScheme(themeScheme)
            }
            .sheet(item: Binding(get: { active ? router.songForTagEdit : nil }, set: { router.songForTagEdit = $0 })) { song in
                EditTagsSheet(song: song).preferredColorScheme(themeScheme)
            }
            .sheet(item: Binding(get: { active ? router.tagEditBatch : nil }, set: { router.tagEditBatch = $0 })) { batch in
                MultiTagEditSheet(songs: batch.songs, album: batch.album).preferredColorScheme(themeScheme)
            }
            .sheet(item: Binding(get: { active ? router.songToShare : nil }, set: { next in
                if next == nil, let current = router.songToShare { current.remove() }
                router.songToShare = next
            })) { prepared in
                AudioFileShareSheet(url: prepared.url) { router.songToShare = nil }
            }
    }
}

/// Songs being added to a playlist (identifiable for the sheet).
private struct SongBatch: Identifiable {
    let songs: [Song]
    var id: [Int64] { songs.map(\.id) }
}

/// Pick a playlist for [songs], or create one with them.
struct AddToPlaylistSheet: View {
    let songs: [Song]
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { newName = ""; creating = true } label: {
                        Label(L("New playlist"), systemImage: "plus")
                            .foregroundStyle(palette.primary)
                    }
                }.toolSectionAppearance()
                if !library.playlists.isEmpty {
                    Section {
                        ForEach(library.playlists) { playlist in
                            Button {
                                actions.add(songs, to: playlist)
                                dismiss()
                            } label: {
                                HStack(spacing: Spacing.md) {
                                    PlaylistCoverView(playlist: playlist)
                                        .frame(width: ArtworkSize.compact, height: ArtworkSize.compact)
                                        .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                                    VStack(alignment: .leading) {
                                        Text(playlist.name).foregroundStyle(palette.onSurface)
                                        Text(countLabel(playlist.songCount, "song")).font(.caption).foregroundStyle(palette.onSurfaceVariant)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                        }
                    }.toolSectionAppearance()
                }
            }
            .modifier(ToolPageAppearance())
            .navigationTitle(songs.count == 1 ? L("Add \"%@\"", songs[0].title) : L("Add %@", countLabel(songs.count, "song")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button(L("Cancel")) { dismiss() } }
            .alert(L("New playlist"), isPresented: $creating) {
                TextField(L("Name"), text: $newName)
                Button(L("Cancel"), role: .cancel) { newName = "" }
                Button(L("Create")) {
                    let chosen = newName
                    newName = ""
                    actions.createPlaylist(chosen, songs: songs)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The "New playlist" dialog's field and buttons.
private struct NewPlaylistAlert: View {
    @Environment(LibraryActions.self) private var actions
    @State private var name = ""

    var body: some View {
        TextField(L("Name"), text: $name)
        Button(L("Cancel"), role: .cancel) { name = "" }
        Button(L("Create")) {
            let chosen = name
            name = ""
            actions.createPlaylist(chosen)
        }
    }
}

/// What the library knows about a song: its tags, its file, and its Spek audio analysis.
struct SongDetailsSheet: View {
    let song: Song
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var libraryActions
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var themeScheme
    @Environment(\.dismiss) private var dismiss
    @State private var analysisResult: AudioAnalysisResult?
    @State private var analysisProgress: Double = 0
    @State private var analysisFailed = false
    @State private var detectedBpm: Int?
    @State private var isDetectingBpm = false
    @State private var embeddedLyrics: String?
    @State private var showFullLyrics = false
    @State private var isEditing = false

    private var liveSong: Song {
        library.songs.first(where: { $0.id == song.id }) ?? song
    }

    init(song: Song) {
        self.song = song
        let cached = SpekAudioAnalysisStore.shared.cachedResult(for: song)
        _analysisResult = State(initialValue: cached)
        _analysisProgress = State(initialValue: cached != nil ? 1.0 : 0.0)
    }

    var body: some View {
        let current = liveSong
        NavigationStack {
            if isEditing {
                EditTagsSheet(song: current, embedded: true) {
                    isEditing = false
                }
            } else {
                List {
                    Section {
                        HStack(spacing: Spacing.md) {
                            SongArtworkView(song: current, maxPixels: 300)
                                .frame(width: 80, height: 80)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(current.title).font(.headline).foregroundStyle(palette.onSurface)
                                Text(current.artist).foregroundStyle(palette.onSurfaceVariant)
                            }
                        }
                        Button {
                            dismiss()
                            libraryActions.fixTags([current])
                        } label: {
                            Label(L("Fix tags online"), systemImage: "wand.and.stars")
                                .foregroundStyle(palette.primary)
                        }
                    }.toolSectionAppearance()

                    AudioAnalysisSections(
                        song: current,
                        externalResult: analysisResult,
                        externalProgress: analysisProgress,
                        externalFailed: analysisFailed
                    )

                    Section(L("Tags")) {
                        row(L("Album"), current.album)
                        row(L("Track"), current.trackNumber > 0 ? "\(current.trackNumber)" : nil)
                        row(L("Disc"), current.discNumber > 0 ? "\(current.discNumber)" : nil)
                        row(L("Year"), current.year > 0 ? "\(current.year)" : nil)
                        row(L("Genre"), current.genre)
                        if let tagBpm = current.bpm {
                            row("BPM", "\(tagBpm) BPM")
                        } else if let detectedBpm {
                            row("BPM", "~\(detectedBpm) BPM (\(L("detected")))")
                        } else if isDetectingBpm {
                            row("BPM", L("Analyzing…"))
                        }
                        row(L("Composer"), current.composer)
                    }.toolSectionAppearance()

                    if let lyricsText = embeddedLyrics?.nonBlank {
                        Section(L("Lyrics")) {
                            Text(lyricsText)
                                .font(.callout)
                                .foregroundStyle(palette.onSurface)
                                .lineLimit(showFullLyrics ? nil : 8)
                                .textSelection(.enabled)
                            if lyricsText.components(separatedBy: .newlines).count > 8 || lyricsText.count > 320 {
                                Button(showFullLyrics ? L("Show less") : L("Show full lyrics")) {
                                    showFullLyrics.toggle()
                                }
                                .foregroundStyle(palette.primary)
                            }
                        }.toolSectionAppearance()
                    }

                    Section(L("File")) {
                        row(L("Duration"), formatDuration(current.durationMs))
                        row(L("Format"), current.codec)
                        row(L("Sample rate"), current.sampleRate > 0 ? String(format: "%.1f kHz", Double(current.sampleRate) / 1000) : nil)
                        row(L("Bit rate"), current.bitrate > 0 ? "\(current.bitrate / 1000) kbps" : nil)
                        row(L("Channels"), current.channels > 0 ? "\(current.channels)" : nil)
                        row(L("Size"), current.fileSize > 0 ? ByteCountFormatter.string(fromByteCount: current.fileSize, countStyle: .file) : nil)
                        row(L("Path"), current.path)
                    }.toolSectionAppearance()
                }
                .modifier(ToolPageAppearance())
                .navigationTitle(L("Info & tags"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Edit")) { isEditing = true }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Done")) { dismiss() }
                    }
                }
            }
        }
        .task(id: isEditing) {
            guard !isEditing else { return }
            let url = current.url
            let tags = await Task.detached(priority: .utility) { TagReader.read(url) }.value
            if !Task.isCancelled {
                embeddedLyrics = tags.lyrics?.nonBlank
            }
        }
        .task(id: song.id) {
            detectedBpm = nil
            if current.bpm == nil && current.durationMs >= 4_000 {
                isDetectingBpm = true
                let windowMs = min(Int64(20_000), current.durationMs)
                let centerStart = max(0, (current.durationMs * 2 / 5) - (windowMs / 2))
                let range = centerStart..<min(current.durationMs, centerStart + windowMs)
                if let slice = await TransitionAnalysisStore.shared.slice(url: current.url, range: range, bins: 1_000),
                   !Task.isCancelled,
                   let bpm = AudioTempoDetector.detectBpm(slice: slice) {
                    detectedBpm = bpm
                }
                isDetectingBpm = false
            }

            if let cached = SpekAudioAnalysisStore.shared.cachedResult(for: song) {
                analysisResult = cached
                analysisFailed = false
                analysisProgress = 1.0
                return
            }
            analysisResult = nil
            analysisFailed = false
            analysisProgress = 0.02
            let computed = await SpekAudioAnalysisStore.shared.analyze(song: song) { p in
                Task { @MainActor in
                    self.analysisProgress = p
                }
            }
            guard !Task.isCancelled else { return }
            if let computed {
                analysisResult = computed
                analysisProgress = 1.0
            } else {
                analysisFailed = true
            }
        }
    }

    @ViewBuilder
    private func row(_ label: String, _ value: String?) -> some View {
        if let value, !value.isBlank {
            LabeledContent(label) { Text(value).foregroundStyle(palette.onSurfaceVariant).multilineTextAlignment(.trailing).textSelection(.enabled) }
        }
    }
}

/// Isolates 120 Hz `PlayerDock` frame updates from `RootView`, `NowPlayingView`, and the library stack.
private struct PlayerDockOverlay: View {
    let screenSize: CGSize
    let playerMotion: PlayerDragState
    let artworkFrames: PlayerArtworkFrames

    @Environment(PlayerDock.self) private var dock
    @Environment(AppRouter.self) private var router

    var body: some View {
        ZStack {
            NowPlayingView(drag: playerMotion)
                .frame(width: screenSize.width, height: screenSize.height)
                .environment(\.playerArtworkInFlight, dock.isMoving)

            PlayerDockCoverHost(openRect: artworkFrames.expanded, screenSize: screenSize)
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .modifier(PlayerDockContainerModifier(screenSize: screenSize))
        .allowsHitTesting(router.presentedTool == nil)
        .accessibilityHidden(router.presentedTool != nil)
        .transition(.identity)
        .zIndex(1)
    }
}

private struct PlayerDockContainerModifier: ViewModifier {
    let screenSize: CGSize
    @Environment(PlayerDock.self) private var dock

    func body(content: Content) -> some View {
        let frame = dock.frame()
        let rect = frame.containerRect(screenSize: screenSize)
        let corner = min(frame.containerCorner, min(rect.width, rect.height) / 2)
        content
            .clipShape(Path(roundedRect: rect, cornerRadius: corner, style: .continuous))
            .background { Color.black.opacity(frame.scrim).ignoresSafeArea() }
    }
}

private struct PlayerDockCoverHost: View {
    let openRect: CGRect
    let screenSize: CGSize
    @Environment(PlayerDock.self) private var dock
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router

    var body: some View {
        let frame = dock.frame()
        if dock.isMoving && frame.docks && router.playerHasArtwork && !router.showsLyrics,
           let song = player.state.currentSong,
           openRect.width > 0 {
            PlayerDockCover(
                song: song,
                frame: frame,
                openRect: openRect,
                screen: screenSize
            )
        }
    }
}

private struct HomeZoomDestinationModifier: ViewModifier {
    let kind: HomeCollectionDestination
    let namespace: Namespace.ID

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            switch kind {
            case .recentlyAdded, .favoriteSongs, .heavyRotation, .genreMix, .moodMix:
                content.navigationTransition(.zoom(sourceID: kind.zoomSourceID, in: namespace))
            case .favoriteAlbums:
                content
            }
        } else {
            content
        }
    }
}
