import SwiftUI

struct AlbumsView: View {
    var body: some View { EntityCategoryView(category: .albums) }
}

/// The single library root; supports a pinned Artist/Album/Playlist, inline section
/// visibility + reordering ("Edit Sections"), 2×2 / 3×3 Recently Added grid, and direct Import.
struct LibraryOverviewView: View {
    @Environment(AppRouter.self) private var router
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var releases = ReleaseChecker.shared
    @AppStorage(LibraryCustomizationPreferences.orderKey) private var storedOrder = LibraryCustomizationPreferences.defaultOrder
    @AppStorage(LibraryCustomizationPreferences.hiddenKey) private var hiddenSections = ""
    @State private var isEditingSections = false

    private var gridColumns: [GridItem] {
        let count = settings.libraryGridColumns
        let spacing: CGFloat = count == 3 ? 10 : 14
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    var body: some View {
        let visibleCategories = LibraryCategory.visible(order: storedOrder, hidden: hiddenSections)
        let recentlyAddedAlbums = library.recentlyAddedAlbums
        let allCategories = LibraryCategory.ordered(storedOrder)
        let hiddenSet = LibraryCategory.hidden(hiddenSections)

        Group {
            if isEditingSections {
                inlineEditor(allCategories: allCategories, hiddenSet: hiddenSet)
                    .transition(.opacity)
            } else {
                LibraryRootScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if case .available(let release) = releases.state {
                            Button { router.open(.settingsPage(.updates)) } label: {
                                HStack(spacing: Spacing.md) {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .foregroundStyle(palette.primary)
                                    Text("amp \(release.tag_name) \(L("is available"))")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(palette.onSurface)
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.onSurfaceVariant)
                                }
                                .padding(.horizontal, Spacing.lg)
                                .padding(.vertical, Spacing.md)
                                .background(palette.surface, in: RoundedRectangle(cornerRadius: Radius.medium, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                                        .strokeBorder(palette.outline.opacity(0.35), lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal, Spacing.gutter)
                            .padding(.bottom, Spacing.sm)
                        }

                        if let pinned = resolvedPinnedItem {
                            pinnedTileView(pinned, editing: false)
                                .padding(.horizontal, Spacing.gutter)
                                .padding(.top, 4)
                                .padding(.bottom, 16)
                        }

                        if visibleCategories.isEmpty {
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                Text(L(LibraryCustomizationText.empty))
                                    .foregroundStyle(.secondary)
                                Button(L("Edit Sections")) { enterEditMode() }
                                    .foregroundStyle(palette.primary)
                            }
                            .padding(.horizontal, Spacing.gutter)
                            .padding(.vertical, Spacing.md)
                        }

                        ForEach(visibleCategories) { category in
                            VStack(spacing: 0) {
                                Button { router.open(category == .songs ? .allSongs : .category(category)) } label: {
                                    HStack(spacing: Spacing.lg) {
                                        Image(systemName: category.icon)
                                            .font(.system(size: 20, weight: .regular))
                                            .foregroundStyle(palette.primary)
                                            .frame(width: 30)
                                        Text(L(category.title))
                                            .font(.system(size: 18, weight: .regular))
                                            .foregroundStyle(palette.onSurface)
                                        Spacer()
                                        if category == .queue {
                                            Text(player.state.queue.isEmpty ? L("empty") : "\(player.state.queue.count)")
                                                .font(.subheadline)
                                                .foregroundStyle(palette.onSurfaceVariant)
                                        } else if category == .streams, player.activeStream != nil {
                                            Image(systemName: player.isStreamPlaying ? "speaker.wave.2.fill" : "antenna.radiowaves.left.and.right")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(palette.primary)
                                        }
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(palette.onSurfaceVariant.opacity(0.6))
                                    }
                                    .frame(minHeight: 50)
                                    .padding(.horizontal, Spacing.gutter)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("libraryCategory.\(category.rawValue)")
                                Rectangle()
                                    .fill(palette.outline.opacity(0.22))
                                    .frame(height: 0.5)
                                    .padding(.leading, Spacing.gutter + 30 + Spacing.lg)
                                    .padding(.trailing, Spacing.gutter)
                            }
                        }

                        if !recentlyAddedAlbums.isEmpty {
                            let isThreeCol = settings.libraryGridColumns == 3
                            VStack(alignment: .leading, spacing: Spacing.md) {
                                Text(L("Recently Added"))
                                    .font(.title2.weight(.bold))
                                    .foregroundStyle(palette.onSurface)
                                    .padding(.horizontal, Spacing.gutter)
                                LazyVGrid(columns: gridColumns, spacing: isThreeCol ? 12 : 18) {
                                    ForEach(recentlyAddedAlbums) { album in
                                        Button { router.open(.album(album.id)) } label: {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Color.clear
                                                    .aspectRatio(1, contentMode: .fit)
                                                    .overlay { AlbumArtworkView(albumId: album.id, maxPixels: 320) }
                                                    .clipShape(RoundedRectangle(cornerRadius: isThreeCol ? Radius.small : Radius.medium, style: .continuous))
                                                    .padding(.bottom, 2)
                                                Text(CollectionDisplayTitle.normalized(album.title))
                                                    .font(.system(size: isThreeCol ? 12.5 : 14, weight: .semibold))
                                                    .foregroundStyle(palette.onSurface)
                                                    .lineLimit(1)
                                                Text(album.artist)
                                                    .font(.system(size: isThreeCol ? 11.5 : 13, weight: .regular))
                                                    .foregroundStyle(palette.onSurfaceVariant)
                                                    .lineLimit(1)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .pressable()
                                        .contextMenu {
                                            Button {
                                                let songs = (try? library.database.songsOfAlbum(album.id)) ?? []
                                                actions.playInOrder(songs, origin: .album(album.id))
                                            } label: { Label(L("Play"), systemImage: "play.fill") }
                                            Button {
                                                settings.togglePin(PinnedLibraryItem(kind: .album, id: album.id))
                                            } label: {
                                                Label(settings.isPinned(.album, id: album.id) ? L("Unpin from Library") : L("Pin to Library"),
                                                      systemImage: settings.isPinned(.album, id: album.id) ? "pin.slash" : "pin")
                                            }
                                            Button { settings.toggleFavoriteAlbum(album.id) } label: {
                                                Label(settings.isAlbumFavorite(album.id) ? L("Remove from Favorites") : L("Add to Favorites"),
                                                      systemImage: settings.isAlbumFavorite(album.id) ? "star.slash" : "star")
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal, Spacing.gutter)
                                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: settings.libraryGridColumns)
                            }
                            .padding(.top, Spacing.xl)
                        }
                    }
                    .padding(.vertical, Spacing.sm)
                }
                .refreshable { library.scan(force: true) }
                .transition(.opacity)
            }
        }
        .tracksLibraryScrolling()
        .task { await releases.checkOnOpen() }
        .toolbar {
            if isEditingSections {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { exitEditMode() } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.circle)
                    .tint(palette.primary)
                    .accessibilityLabel(L("Done"))
                    .accessibilityIdentifier("finishEditingLibrarySections")
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { enterEditMode() } label: {
                            Label(L("Edit Sections"), systemImage: "pencil")
                        }
                        .accessibilityIdentifier("customizeLibrary")
                        Divider()
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                                settings.libraryGridColumns = 2
                            }
                        } label: {
                            Label(L("2×2 Grid"), systemImage: settings.libraryGridColumns == 2 ? "checkmark" : "square.grid.2x2")
                        }
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
                                settings.libraryGridColumns = 3
                            }
                        } label: {
                            Label(L("3×3 Grid"), systemImage: settings.libraryGridColumns == 3 ? "checkmark" : "square.grid.3x3")
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel(L("Edit Sections & Grid"))
                    .accessibilityIdentifier("librarySectionsMenu")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(L("Wi-Fi Transfer"), systemImage: "wifi") { router.open(Tool.wifiTransfer) }
                        Button(L("Sound Capsule"), systemImage: "chart.bar.xaxis") { router.open(Tool.soundCapsule) }
                        Button(L("Auto Fix Tags"), systemImage: "wand.and.stars") { router.open(Tool.autoFixTags) }
                        Button(L("Artwork Fetcher"), systemImage: "photo.on.rectangle.angled") { router.open(Tool.artworkFetcher) }
                        Divider()
                        Button(L("New playlist"), systemImage: "music.note.list") { router.showsNewPlaylist = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel(L("Library options"))
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.showsAddMusic = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(L("Import music"))
                    .accessibilityIdentifier("libraryImportButton")
                }
            }
        }
    }

    // MARK: - Inline Editor

    private func inlineEditor(allCategories: [LibraryCategory], hiddenSet: Set<LibraryCategory>) -> some View {
        List {
            if let pinned = resolvedPinnedItem {
                Section {
                    pinnedTileView(pinned, editing: true)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: Spacing.gutter, bottom: 12, trailing: Spacing.gutter))
                }
            }

            Section {
                ForEach(allCategories) { category in
                    let visible = !hiddenSet.contains(category)
                    Button { toggleCategory(category) } label: {
                        HStack(spacing: 16) {
                            Image(systemName: visible ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 22, weight: .regular))
                                .foregroundStyle(visible ? palette.primary : palette.onSurfaceVariant.opacity(0.35))
                                .frame(width: 24, height: 24)

                            Image(systemName: category.icon)
                                .font(.system(size: 19, weight: .medium))
                                .foregroundStyle(palette.primary)
                                .frame(width: 28, alignment: .center)

                            Text(L(category.title))
                                .font(.body)
                                .foregroundStyle(palette.onSurface)
                                .lineLimit(1)

                            Spacer(minLength: 8)
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .deleteDisabled(true)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 16))
                    .listRowSeparatorTint(palette.outline.opacity(0.24))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("\(visible ? L(LibraryCustomizationText.hide) : L(LibraryCustomizationText.show)) \(L(category.title))")
                    .accessibilityValue(visible ? L(LibraryCustomizationText.visible) : L(LibraryCustomizationText.hidden))
                    .accessibilityIdentifier("libraryCategoryVisible.\(category.rawValue)")
                }
                .onMove { source, destination in
                    var order = LibraryCategory.ordered(storedOrder)
                    order.move(fromOffsets: source, toOffset: destination)
                    storedOrder = order.map(\.rawValue).joined(separator: ",")
                }
            } footer: {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text(L(LibraryCustomizationText.instructions))
                        .font(.footnote)
                        .foregroundStyle(palette.onSurfaceVariant)
                    Button(L("Restore defaults")) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                            storedOrder = LibraryCustomizationPreferences.defaultOrder
                            hiddenSections = ""
                        }
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.primary)
                }
                .padding(.top, Spacing.sm)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(palette.background.ignoresSafeArea())
        .environment(\.editMode, .constant(.active))
    }

    // MARK: - Pinned Item

    private enum ResolvedPinnedItem {
        case artist(Artist)
        case album(Album)
        case playlist(Playlist)
    }

    private var resolvedPinnedItem: ResolvedPinnedItem? {
        guard let item = settings.pinnedLibraryItem else { return nil }
        switch item.kind {
        case .artist:
            return library.artist(item.id).map { .artist($0) }
        case .album:
            return library.album(item.id).map { .album($0) }
        case .playlist:
            return library.playlist(item.id).map { .playlist($0) }
        }
    }

    private func pinnedTileView(_ item: ResolvedPinnedItem, editing: Bool) -> some View {
        let side: CGFloat = 122
        return ZStack(alignment: .topLeading) {
            Button {
                guard !editing else { return }
                switch item {
                case .artist(let a): router.open(.artist(a.id))
                case .album(let a): router.open(.album(a.id))
                case .playlist(let p): router.open(.playlist(p.id))
                }
            } label: {
                VStack(spacing: 6) {
                    Group {
                        switch item {
                        case .artist(let artist):
                            ArtistArtworkView(artist: artist, fontSize: 40, maxPixels: 300)
                                .clipShape(Circle())
                        case .album(let album):
                            AlbumArtworkView(albumId: album.id, maxPixels: 300)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        case .playlist(let playlist):
                            PlaylistCoverView(playlist: playlist)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                    .frame(width: side, height: side)
                    .shadow(color: Color.black.opacity(0.10), radius: 8, y: 3)

                    switch item {
                    case .artist(let artist):
                        Text(artist.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                    case .album(let album):
                        Text(CollectionDisplayTitle.normalized(album.title))
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                    case .playlist(let playlist):
                        Text(playlist.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(palette.onSurface)
                            .lineLimit(1)
                    }
                }
                .frame(width: side)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(role: .destructive) {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                        settings.pinnedLibraryItem = nil
                    }
                } label: {
                    Label(L("Unpin from Library"), systemImage: "pin.slash")
                }
            }

            if editing {
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.86)) {
                        settings.pinnedLibraryItem = nil
                    }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.system(size: 24))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .red)
                        .shadow(color: .black.opacity(0.2), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .offset(x: -4, y: -4)
                .accessibilityLabel(L("Unpin from Library"))
            }
        }
    }

    private func toggleCategory(_ category: LibraryCategory) {
        var hidden = LibraryCategory.hidden(hiddenSections)
        if hidden.contains(category) { hidden.remove(category) }
        else { hidden.insert(category) }
        hiddenSections = LibraryCategory.allCases.filter { hidden.contains($0) }.map(\.rawValue).joined(separator: ",")
    }

    private func enterEditMode() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86)) {
            isEditingSections = true
        }
    }

    private func exitEditMode() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.86)) {
            isEditingSections = false
        }
    }
}

struct LibraryShelfView: View {
    let shelf: LibraryShelf
    @ViewBuilder var body: some View {
        switch shelf {
        case .favorites: AllSongsView(category: .favorites)
        case .artists: EntityCategoryView(category: .artists)
        case .playlists: EntityCategoryView(category: .playlists)
        }
    }
}

/// A plain list of tracks that plays from the tapped one.
struct SongList: View {
    let songs: [Song]
    var emptyMessage = ""
    var emptyIcon = "music.note"
    var origin: CollectionRef?
    var showTrackNumbers = false
    var source: PlaybackSource?
    var selection: Binding<Set<Int64>>? = nil
    var showsFileDetails = false
    var continuousFromSearch = false
    var onPlay: (() -> Void)? = nil
    var onPlaySong: ((Song) -> Void)? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @State private var prefetchThrottle = SongPrefetchThrottle()

    var body: some View {
        let songActions = router.songActions(actions, source: source ?? origin.map { PlaybackSource($0) })
        let currentId = player.currentSongID
        LazyVStack(spacing: 0) {
            if songs.isEmpty {
                EmptyState(message: emptyMessage, systemImage: emptyIcon)
            }
            ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                let thumbURL = showTrackNumbers ? song.url : library.listThumbnailURL(for: song)
                let trackRank = showTrackNumbers ? (index + 1) : nil
                VStack(spacing: 0) {
                    if let selection {
                        Button {
                            if selection.wrappedValue.contains(song.id) { selection.wrappedValue.remove(song.id) }
                            else { selection.wrappedValue.insert(song.id) }
                        } label: {
                            HStack(spacing: 0) {
                                Image(systemName: selection.wrappedValue.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                    .frame(width: 44, height: 44)
                                TrackRow(song: song, isCurrent: song.id == currentId, showsFileDetails: showsFileDetails, showsActions: false, artworkURL: thumbURL, actions: songActions, onTap: {})
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(SongRowText.accessibilityLabel(song, includingFileDetails: showsFileDetails))
                        .accessibilityValue(selection.wrappedValue.contains(song.id) ? "Selected" : "Not selected")
                    } else {
                        TrackRow(song: song, isCurrent: song.id == currentId, showTrackNumber: showTrackNumbers, displayTrackNumber: trackRank, showsFileDetails: showsFileDetails, artworkURL: thumbURL, actions: songActions) {
                            onPlay?()
                            onPlaySong?(song)
                            if player.currentSongID != song.id {
                                if continuousFromSearch && settings.continuousPlayback {
                                    let resolved = ContinuousPlayback.queue(startingAt: song, allSongs: library.songs, facts: library.browseFacts)
                                    actions.play(resolved.songs, startIndex: resolved.startIndex, origin: nil, source: .library)
                                } else {
                                    actions.play(songs, startIndex: index, origin: origin, source: source)
                                }
                            } else if !player.state.isPlaying {
                                player.play()
                            }
                            router.openPlayer()
                        }
                    }
                }
                .id(song.listScrollAnchor)
                .onAppear {
                    if !showTrackNumbers {
                        prefetchThrottle.appearCount &+= 1
                        if prefetchThrottle.appearCount % 4 == 0 {
                            prefetchAhead(afterIndex: index)
                        }
                    }
                }
            }
        }
        .scrollTargetLayout()
    }

    private func prefetchAhead(afterIndex index: Int) {
        guard index + 1 < songs.count else { return }
        let end = min(index + 21, songs.count)
        let urls = songs[(index + 1)..<end].map { library.listThumbnailURL(for: $0) }
        ArtworkLoader.shared.prefetch(urls: urls, maxPixels: 144)
    }
}

private final class SongPrefetchThrottle {
    var appearCount = 0
}
