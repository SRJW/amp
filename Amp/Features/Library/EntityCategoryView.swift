import SwiftUI

private struct BrowseBucket: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let filterValue: String
    let yearValue: Int
    let songCount: Int
}

/// Existing album/artist/playlist/genre/year/composer cards live inside one category scaffold.
struct EntityCategoryView: View {
    let category: LibraryCategory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @AppStorage private var sort: String
    @State private var query = ""
    @State private var showsSearch = false
    @State private var selecting = false
    @State private var selected = Set<Int64>()
    @State private var resolvedGridItems: [NativeEntityItem] = []
    @State private var resolvedGridAnchors: [String: Int] = [:]
    @State private var resolvedFolders: [String] = []
    @State private var resolvedBuckets: [BrowseBucket] = []
    @State private var resolvedSongs: [Song] = []
    @State private var resolvedAnchors: [String: String] = [:]
    @State private var loaded = false
    @State private var scrollHandle = NativeScrollHandle()
    @State private var focused = false

    init(category: LibraryCategory) {
        self.category = category
        _sort = AppStorage(wrappedValue: category.defaultSort.rawValue, "library.\(category.rawValue).sort")
    }

    private var usesNativeGrid: Bool {
        !selecting && (category == .albums || category == .artists || category == .albumArtists || category == .playlists)
    }

    private struct LoadKey: Equatable {
        let contentRevision: Int
        let statsRevision: Int
        let category: LibraryCategory
        let sort: String
        let query: String
        let selecting: Bool
        let favoriteAlbumIds: [Int64]
    }

    private var loadKey: LoadKey {
        let needsStats = category == .mostPlayed || category == .recentlyPlayed
            || sort == LibrarySort.recentlyAdded.rawValue
            || sort == LibrarySort.recentlyPlayed.rawValue
            || sort == LibrarySort.mostPlayed.rawValue
        return LoadKey(
            contentRevision: library.contentRevision,
            statsRevision: needsStats ? library.statsRevision : 0,
            category: category,
            sort: sort,
            query: query,
            selecting: selecting,
            favoriteAlbumIds: category == .albums ? settings.stored.favoriteAlbumIds : []
        )
    }

    private var cachedGrid: LibraryStore.CachedEntityGrid? {
        guard usesNativeGrid, query.trimmed.isEmpty else { return nil }
        return library.cachedEntityGrid(category: category, sortRaw: sort)
    }

    var body: some View {
        let precomputed = cachedGrid
        let tracks = !resolvedSongs.isEmpty ? resolvedSongs : (precomputed?.songs ?? [])
        Group {
            if usesNativeGrid {
                let rawItems = !resolvedGridItems.isEmpty ? resolvedGridItems : (precomputed?.items ?? [])
                let favoriteAlbums = category == .albums ? Set(settings.stored.favoriteAlbumIds) : []
                let effectiveItems = category == .albums
                    ? rawItems.map { item in
                        var updated = item
                        updated.isFavorite = favoriteAlbums.contains(item.id)
                        return updated
                    }
                    : rawItems
                let effectiveAnchors = !resolvedGridAnchors.isEmpty ? resolvedGridAnchors : (precomputed?.anchors ?? [:])
                let showsAlphabet = (LibrarySort(rawValue: sort) ?? .title).supportsAlphabetIndex && effectiveAnchors.count > 1
                ZStack(alignment: .bottomTrailing) {
                    NativeEntityGridView(
                        items: effectiveItems,
                        showsAlphabetPadding: showsAlphabet,
                        emptyMessage: L("No results in %@.", L(category.title)),
                        emptyIcon: category.icon,
                        isLoading: !loaded && precomputed == nil,
                        palette: palette,
                        artworkChangeVersion: ArtworkChangeBroker.shared.version,
                        scrollHandle: scrollHandle,
                        onSelect: { item in
                            remember()
                            switch category {
                            case .albums: router.open(.album(item.id))
                            case .artists, .albumArtists: router.open(.artist(item.id))
                            case .playlists: router.open(.playlist(item.id))
                            default: break
                            }
                        },
                        onRefresh: { library.scan(force: true) }
                    ) {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            headerSection(tracks: tracks)
                        }
                        .padding(.top, Spacing.sm)
                    }
                    .ignoresSafeArea()

                    if showsAlphabet {
                        AlphabetIndexView(anchors: effectiveAnchors, reversed: sort == LibrarySort.titleDescending.rawValue, scrollHandle: scrollHandle) { idx in
                            scrollHandle.scrollToGridItem?(idx, false)
                        }
                    }
                }
                .tracksLibraryScrolling(usesUIKit: true)
            } else {
                let anchors = resolvedAnchors
                let showsAlphabetIndex = category != .radio && anchors.count > 1
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            headerSection(tracks: tracks)
                            if selecting {
                                SongSelectionBar(songs: tracks, selected: $selected)
                                SongList(songs: tracks, emptyMessage: "No songs in this category.", emptyIcon: category.icon,
                                         selection: $selected, showsFileDetails: true)
                            } else if loaded {
                                nonGridEntities
                            } else {
                                ProgressView().frame(maxWidth: .infinity).padding()
                            }
                        }.padding(.vertical, Spacing.sm)
                    }
                    .scrollIndicators(showsAlphabetIndex ? .hidden : .automatic)
                    .padding(.trailing, showsAlphabetIndex ? SongAlphabetMetrics.width : 0)
                    .overlay(alignment: .bottomTrailing) {
                        if showsAlphabetIndex {
                            AlphabetIndexView(anchors: anchors, reversed: sort == LibrarySort.titleDescending.rawValue, topClearance: SongAlphabetMetrics.topClearance) { id in
                                proxy.scrollTo(id, anchor: .top)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { library.scan(force: true) }
                .tracksLibraryScrolling()
            }
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar(showsSearch ? .hidden : .visible, for: .navigationBar)
        .task(id: loadKey) {
            await computeEntities()
        }
    }

    @ViewBuilder
    private func headerSection(tracks: [Song]) -> some View {
        CategoryHeader(
            title: category.title,
            icon: category.icon,
            count: tracks.count,
            selecting: selecting,
            shuffle: { remember(); actions.playShuffled(tracks) },
            play: { remember(); actions.playInOrder(tracks) },
            search: openSearch,
            select: { selecting.toggle(); if !selecting { selected.removeAll() } },
            options: {
                Picker("Sort by", selection: $sort) {
                    let choices: [LibrarySort] = category == .albums ? LibrarySort.albums : (category == .years ? [.newestYear, .oldestYear] : [.title, .titleDescending])
                    ForEach(choices, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                }
                if category == .playlists { Button("New playlist", systemImage: "plus") { router.showsNewPlaylist = true } }
                Button("Import music", systemImage: "plus") { router.showsAddMusic = true }
            },
            isSearching: showsSearch,
            searchContent: { namespace in
                VStack(spacing: Spacing.sm) {
                    GlassSearchField(text: $query, prompt: "Search \(category.title.lowercased())", focused: $focused,
                                     close: closeSearch,
                                     historyScope: "browse." + category.title.lowercased(), morphNamespace: namespace)
                    if query.trimmed.isEmpty {
                        RecentSearchesView(scope: "browse." + category.title.lowercased()) { query = $0; focused = true }
                    }
                }
            }
        )
    }

    private func openSearch() {
        withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = true }
        focused = true
    }

    private func closeSearch() {
        focused = false
        query = ""
        withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = false }
    }

    private func computeEntities() async {
        if let cached = cachedGrid {
            resolvedGridItems = cached.items
            resolvedGridAnchors = cached.anchors
            resolvedSongs = cached.songs
            loaded = true
            let initialURLs = cached.items.prefix(16).compactMap(\.audioArtworkURL)
            if !initialURLs.isEmpty { ArtworkLoader.shared.prefetch(urls: initialURLs, maxPixels: 320) }
            let initialPaths = cached.items.prefix(16).compactMap(\.fileArtworkPath)
            if !initialPaths.isEmpty { ArtworkLoader.shared.prefetchFiles(paths: initialPaths, maxPixels: 320) }
            return
        }
        let category = self.category
        let sortRaw = self.sort
        let query = self.query
        let selecting = self.selecting
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(30)) }
        guard !Task.isCancelled else { return }

        let allAlbums = library.albums
        let allSongs = library.songs
        let allArtists = category == .albumArtists ? library.albumArtists : library.artists
        let albumArtistAlbums = library.albumArtistAlbums
        let allPlaylists = library.playlists
        let facts = library.browseFacts
        let lastPlayed = library.albumLastPlayed
        let albumCovers = library.albumCoverSong
        let database = library.database
        let favoriteAlbumIds = category == .albums ? Set(settings.stored.favoriteAlbumIds) : []

        let computed = await Task.detached(priority: .userInitiated) { () -> ([NativeEntityItem], [String: Int], [String], [BrowseBucket], [Song], [String: String]) in
            let match = SectionSearch(query)
            let isSearching = !match.isEmpty
            var gridItems: [NativeEntityItem] = []
            var gridAnchors: [String: Int] = [:]
            var folders: [String] = []
            var buckets: [BrowseBucket] = []
            var songs: [Song] = []

            func rankedByName<T>(_ items: [T], name: (T) -> String) -> [T] {
                if isSearching {
                    return items
                        .compactMap { item -> (T, Int, String)? in
                            let label = name(item)
                            let s = match.score(primary: label)
                            return s > 0 ? (item, s, label) : nil
                        }
                        .sorted { a, b in
                            if a.1 != b.1 { return a.1 > b.1 }
                            if a.2.count != b.2.count { return a.2.count < b.2.count }
                            return a.2.localizedStandardCompare(b.2) == .orderedAscending
                        }
                        .map(\.0)
                }
                let sorted = items.sorted { a, b in
                    let na = name(a), nb = name(b)
                    let aLet = SongAlphabet.key(na) != "#"
                    let bLet = SongAlphabet.key(nb) != "#"
                    if aLet != bLet { return aLet }
                    let order = na.localizedStandardCompare(nb)
                    return sortRaw == LibrarySort.titleDescending.rawValue
                        ? order == .orderedDescending : order == .orderedAscending
                }
                return sorted
            }

            switch category {
            case .albums:
                let albums = AlbumBrowseRequest(albums: allAlbums, songs: allSongs, facts: facts,
                                                lastPlayed: lastPlayed, query: query, sort: LibrarySort(rawValue: sortRaw) ?? .title).results()
                let ids = Set(albums.map(\.id))
                songs = allSongs.filter { ids.contains($0.albumId) }
                gridItems = albums.map { album in
                    NativeEntityItem(
                        id: album.id,
                        title: album.title,
                        subtitle: album.artist,
                        audioArtworkURL: albumCovers[album.id]?.url,
                        fileArtworkPath: nil,
                        circular: false,
                        monogram: nil,
                        placeholderSymbol: "square.stack",
                        isFavorite: favoriteAlbumIds.contains(album.id)
                    )
                }
                gridAnchors = isSearching || !(LibrarySort(rawValue: sortRaw) ?? .title).supportsAlphabetIndex ? [:] : SongAlphabet.indexAnchors(albums) {
                    sortRaw == LibrarySort.artist.rawValue ? $0.artist : $0.title
                }
            case .artists:
                let artists = rankedByName(allArtists, name: \.name)
                let ids = Set(artists.map(\.id))
                songs = allSongs.filter { ids.contains($0.artistId) }
                gridItems = artists.map { artist in
                    let letter = artist.name.trimmed.first.map { String($0).uppercased() } ?? "?"
                    return NativeEntityItem(
                        id: artist.id,
                        title: artist.name,
                        subtitle: countLabel(artist.songCount, "song"),
                        audioArtworkURL: nil,
                        fileArtworkPath: artist.artworkPath.map(LibraryPaths.resolveImage),
                        circular: true,
                        monogram: letter,
                        placeholderSymbol: "person"
                    )
                }
                gridAnchors = isSearching ? [:] : SongAlphabet.indexAnchors(artists, title: \.name)
            case .albumArtists:
                let artists = rankedByName(allArtists, name: \.name)
                let ids = artists.reduce(into: Set<Int64>()) { $0.formUnion(albumArtistAlbums[$1.id] ?? []) }
                songs = allSongs.filter { ids.contains($0.albumId) }
                gridItems = artists.map { artist in
                    let letter = artist.name.trimmed.first.map { String($0).uppercased() } ?? "?"
                    return NativeEntityItem(
                        id: artist.id,
                        title: artist.name,
                        subtitle: countLabel(artist.songCount, "song"),
                        audioArtworkURL: nil,
                        fileArtworkPath: artist.artworkPath.map(LibraryPaths.resolveImage),
                        circular: true,
                        monogram: letter,
                        placeholderSymbol: "person"
                    )
                }
                gridAnchors = isSearching ? [:] : SongAlphabet.indexAnchors(artists, title: \.name)
            case .playlists:
                let playlists = rankedByName(allPlaylists, name: \.name)
                let ids = Set(playlists.flatMap { (try? database.playlistEntries($0.id))?.map(\.song.id) ?? [] })
                songs = allSongs.filter { ids.contains($0.id) }
                gridItems = playlists.map { playlist in
                    NativeEntityItem(
                        id: playlist.id,
                        title: playlist.name,
                        subtitle: countLabel(playlist.songCount, "song"),
                        audioArtworkURL: nil,
                        fileArtworkPath: playlist.artworkPath.map(LibraryPaths.resolveImage),
                        circular: false,
                        monogram: nil,
                        placeholderSymbol: "music.note.list"
                    )
                }
                gridAnchors = isSearching ? [:] : SongAlphabet.indexAnchors(playlists, title: \.name)
            case .folders:
                let uniqueFolders = Array(Set(allSongs.map { ($0.path as NSString).deletingLastPathComponent }))
                if isSearching {
                    folders = uniqueFolders
                        .compactMap { folder -> (String, Int)? in
                            let leaf = (folder as NSString).lastPathComponent
                            let s = match.score(primary: leaf.isEmpty ? folder : leaf, secondary: leaf.isEmpty ? [] : [folder])
                            return s > 0 ? (folder, s) : nil
                        }
                        .sorted { a, b in
                            if a.1 != b.1 { return a.1 > b.1 }
                            return a.0.localizedStandardCompare(b.0) == .orderedAscending
                        }
                        .map(\.0)
                } else {
                    let sorted = uniqueFolders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                    folders = sortRaw == LibrarySort.titleDescending.rawValue ? Array(sorted.reversed()) : sorted
                }
                let paths = Set(folders)
                songs = allSongs.filter { paths.contains(($0.path as NSString).deletingLastPathComponent) }
            case .genres:
                var map: [String: (title: String, value: String, ids: Set<Int64>)] = [:]
                for song in allSongs {
                    let list = Genres.parse(song.genre)
                    if list.isEmpty {
                        var existing = map[LibraryBrowse.untaggedGenre] ?? (L("Untagged"), LibraryBrowse.untaggedGenre, [])
                        existing.ids.insert(song.id)
                        map[LibraryBrowse.untaggedGenre] = existing
                    } else {
                        for g in list {
                            let key = SectionSearch.key(g)
                            var existing = map[key] ?? (g, g, [])
                            existing.ids.insert(song.id)
                            map[key] = existing
                        }
                    }
                }
                let rawBuckets = map.map { key, entry in
                    BrowseBucket(id: key, title: entry.title, filterValue: entry.value, yearValue: 0, songCount: entry.ids.count)
                }
                buckets = rankedByName(rawBuckets, name: \.title)
                let matchedIDs = buckets.reduce(into: Set<Int64>()) { acc, bucket in
                    if let ids = map[bucket.id]?.ids { acc.formUnion(ids) }
                }
                songs = allSongs.filter { matchedIDs.contains($0.id) }
            case .years:
                var map: [Int: Set<Int64>] = [:]
                for song in allSongs {
                    map[song.year, default: []].insert(song.id)
                }
                let rawBuckets = map.map { year, ids in
                    BrowseBucket(id: String(year), title: year > 0 ? String(year) : L("Unknown year"), filterValue: "", yearValue: year, songCount: ids.count)
                }
                if isSearching {
                    buckets = rawBuckets
                        .compactMap { b -> (BrowseBucket, Int)? in
                            let s = match.score(primary: b.title)
                            return s > 0 ? (b, s) : nil
                        }
                        .sorted { a, b in
                            if a.1 != b.1 { return a.1 > b.1 }
                            return a.0.yearValue > b.0.yearValue
                        }
                        .map(\.0)
                } else {
                    let oldest = sortRaw == LibrarySort.oldestYear.rawValue
                    buckets = rawBuckets.sorted { a, b in
                        if (a.yearValue > 0) != (b.yearValue > 0) { return a.yearValue > 0 }
                        if a.yearValue != b.yearValue { return oldest ? a.yearValue < b.yearValue : a.yearValue > b.yearValue }
                        return a.title.localizedStandardCompare(b.title) == .orderedAscending
                    }
                }
                let matchedYears = Set(buckets.map(\.yearValue))
                songs = allSongs.filter { matchedYears.contains($0.year) }
            case .composers:
                var map: [String: (title: String, value: String, ids: Set<Int64>)] = [:]
                for song in allSongs {
                    let raw = (song.composer ?? "").trimmed
                    let key = raw.isEmpty ? "__untagged__" : SectionSearch.key(raw)
                    var existing = map[key] ?? (raw.isEmpty ? L("Unknown composer") : raw, raw, [])
                    existing.ids.insert(song.id)
                    map[key] = existing
                }
                let rawBuckets = map.map { key, entry in
                    BrowseBucket(id: key, title: entry.title, filterValue: entry.value, yearValue: 0, songCount: entry.ids.count)
                }
                buckets = rankedByName(rawBuckets, name: \.title)
                let matchedIDs = buckets.reduce(into: Set<Int64>()) { acc, bucket in
                    if let ids = map[bucket.id]?.ids { acc.formUnion(ids) }
                }
                songs = allSongs.filter { matchedIDs.contains($0.id) }
            default:
                songs = SongBrowseRequest(songs: allSongs, facts: facts, query: query, sort: .title).results()
            }

            let anchors: [String: String]
            if isSearching || !(LibrarySort(rawValue: sortRaw) ?? .title).supportsAlphabetIndex {
                anchors = [:]
            } else if selecting {
                anchors = SongAlphabet.anchors(songs, id: \.listScrollAnchor, title: \.title)
            } else if category == .folders {
                anchors = SongAlphabet.anchors(folders, id: { "amp-entity-folder-\($0)" }) { folder in
                    let name = (folder as NSString).lastPathComponent
                    return name.isEmpty ? "Music folder" : name
                }
            } else if category == .genres || category == .composers {
                anchors = SongAlphabet.anchors(buckets, id: { "amp-entity-bucket-\($0.id)" }, title: \.title)
            } else {
                anchors = [:]
            }
            return (gridItems, gridAnchors, folders, buckets, songs, anchors)
        }.value

        guard !Task.isCancelled else { return }
        resolvedGridItems = computed.0
        resolvedGridAnchors = computed.1
        resolvedFolders = computed.2
        resolvedBuckets = computed.3
        resolvedSongs = computed.4
        resolvedAnchors = computed.5
        loaded = true

        if usesNativeGrid && query.trimmed.isEmpty {
            library.storeCachedEntityGrid(
                .init(items: computed.0, anchors: computed.1, songs: computed.4),
                category: category,
                sortRaw: sortRaw
            )
        }

        // Warm the initial viewport's artwork at low priority.
        let initialURLs = computed.0.prefix(16).compactMap(\.audioArtworkURL)
        if !initialURLs.isEmpty { ArtworkLoader.shared.prefetch(urls: initialURLs, maxPixels: 320) }
        let initialPaths = computed.0.prefix(16).compactMap(\.fileArtworkPath)
        if !initialPaths.isEmpty { ArtworkLoader.shared.prefetchFiles(paths: initialPaths, maxPixels: 320) }
    }

    @ViewBuilder private var nonGridEntities: some View {
        switch category {
        case .folders:
            if resolvedFolders.isEmpty { empty }
            ForEach(resolvedFolders, id: \.self) { folder in
                Button { remember(); router.open(.songFolder(folder)) } label: {
                    Label(folder.isEmpty ? "Music folder" : folder, systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, Spacing.gutter)
                }
                .buttonStyle(.plain)
                .id("amp-entity-folder-\(folder)")
            }
        case .genres, .years, .composers:
            if resolvedBuckets.isEmpty { empty }
            ForEach(resolvedBuckets) { bucket in
                Button {
                    remember()
                    switch category {
                    case .genres: router.open(.genreSongs(bucket.filterValue))
                    case .years: router.open(.yearSongs(bucket.yearValue))
                    case .composers: router.open(.composerSongs(bucket.filterValue))
                    default: break
                    }
                } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: category.icon)
                            .foregroundStyle(palette.primary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bucket.title)
                                .font(.body.weight(.medium))
                                .foregroundStyle(palette.onSurface)
                                .lineLimit(1)
                            Text(countLabel(bucket.songCount, "song"))
                                .font(.caption)
                                .foregroundStyle(palette.onSurfaceVariant)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.onSurfaceVariant.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .padding(.horizontal, Spacing.gutter)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id("amp-entity-bucket-\(bucket.id)")
            }
        case .radio:
            if library.songs.isEmpty { empty } else { RadioStationShelf() }
        default: EmptyView()
        }
    }

    private var empty: some View { EmptyState(message: L("No results in %@.", L(category.title)), systemImage: category.icon) }
    private func remember() { SearchHistoryStore.shared.remember(query, in: "browse." + category.title.lowercased()) }
}

struct SongSelectionBar: View {
    let songs: [Song]
    @Binding var selected: Set<Int64>
    var album: Album? = nil
    var onDone: (() -> Void)? = nil
    @Environment(AppRouter.self) private var router
    @Environment(LibraryActions.self) private var actions
    @State private var pendingDeletion: [Song] = []
    @State private var confirmsDeletion = false
    private var selectedSongs: [Song] { songs.filter { selected.contains($0.id) } }
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.xs) {
                Text("\(selectedSongs.count) selected")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("Select all") { selected = Set(songs.map(\.id)) }
                Button("Clear") { selected.removeAll() }
                if let onDone {
                    Button(L("Done"), action: onDone)
                        .fontWeight(.semibold)
                }
            }
            .controlSize(.small)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.xs) {
                    Button("Add to playlist", systemImage: "text.badge.plus") { router.songsForPlaylist = selectedSongs }
                    Button(L("Edit tags"), systemImage: "pencil") { router.editTags(selectedSongs, album: album) }
                    Button("Delete", systemImage: "trash", role: .destructive) { pendingDeletion = selectedSongs; confirmsDeletion = true }
                }
                .controlSize(.small)
                .disabled(selectedSongs.isEmpty)
            }
        }
        .buttonStyle(.bordered).padding(.horizontal, Spacing.gutter)
        .onChange(of: songs) { _, songs in selected.formIntersection(songs.map(\.id)) }
        .alert("Delete \(countLabel(pendingDeletion.count, "song")) from device?", isPresented: $confirmsDeletion) {
            Button("Delete from device", role: .destructive) { selected.subtract(actions.deleteFromDevice(pendingDeletion)); pendingDeletion = [] }
            Button("Cancel", role: .cancel) { pendingDeletion = [] }
        } message: { Text("This permanently removes the selected audio files from amp, Files, the library and playlists. It cannot be undone. Separate copies elsewhere are kept.") }
    }
}
