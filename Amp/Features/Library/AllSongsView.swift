import SwiftUI
import UIKit

/// Songs keeps amp's theme, with collection-wide play, focused tools and explicit bulk actions.
struct AllSongsView: View {
    var folderPath: String? = nil
    var category: LibraryCategory = .songs
    var genreFilter: String? = nil
    var yearFilter: Int? = nil
    var composerFilter: String? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage private var sort: String
    @State private var selecting = false
    @State private var selected = Set<Int64>()
    @State private var pendingDeletion: [Song] = []
    @State private var confirmsDeletion = false
    @AppStorage private var query: String
    @AppStorage private var showsSearch: Bool
    @AppStorage private var showsFilters: Bool
    @AppStorage private var added: SongAddedPeriod
    @AppStorage private var genre: String
    @AppStorage private var mood: LibraryMood
    @AppStorage private var format: String
    @State private var results: [Song]?
    @State private var rows: [NativeSongRow] = []
    @State private var indexAnchors: [String: Int] = [:]
    @State private var genres: [String] = []
    @State private var formats: [String] = []
    @State private var scrollHandle = NativeScrollHandle()
    @State private var searchFocused = false

    init(folderPath: String? = nil, category: LibraryCategory = .songs,
         genreFilter: String? = nil, yearFilter: Int? = nil, composerFilter: String? = nil) {
        self.folderPath = folderPath
        self.category = category
        self.genreFilter = genreFilter
        self.yearFilter = yearFilter
        self.composerFilter = composerFilter
        let key = category == .songs ? "library.songs.sort" : "library.\(category.rawValue).sort"
        _sort = AppStorage(wrappedValue: category.defaultSort.rawValue, key)
        // Filters belong to a collection, not to a temporary navigation view.
        // Scoped keys are isolated so a filter cannot silently affect another folder/tag view.
        let scope: String
        if let folderPath { scope = "folder." + Data(folderPath.utf8).base64EncodedString() }
        else if let genreFilter { scope = "genre." + Data(genreFilter.utf8).base64EncodedString() }
        else if let yearFilter { scope = "year.\(yearFilter)" }
        else if let composerFilter { scope = "composer." + Data(composerFilter.utf8).base64EncodedString() }
        else { scope = category.rawValue }
        let prefix = "library.\(scope).filters."
        _query = AppStorage(wrappedValue: "", prefix + "query")
        _showsSearch = AppStorage(wrappedValue: false, prefix + "showsSearch")
        _showsFilters = AppStorage(wrappedValue: false, prefix + "showsFilters")
        _added = AppStorage(wrappedValue: .any, prefix + "added")
        _genre = AppStorage(wrappedValue: "", prefix + "genre")
        _mood = AppStorage(wrappedValue: .all, prefix + "mood")
        _format = AppStorage(wrappedValue: "", prefix + "format")
    }

    private var hasExplicitSubfilter: Bool {
        folderPath != nil || genreFilter != nil || yearFilter != nil || composerFilter != nil
    }

    private var destination: Route {
        if let folderPath { return .songFolder(folderPath) }
        if let genreFilter { return .genreSongs(genreFilter) }
        if let yearFilter { return .yearSongs(yearFilter) }
        if let composerFilter { return .composerSongs(composerFilter) }
        return category == .songs ? .allSongs : .category(category)
    }

    private var readyRevealRequest: SongRevealRequest? {
        guard let request = router.songReveal, request.destination == destination,
              rows.contains(where: { $0.song.id == request.songID }) else { return nil }
        return request
    }

    private var scopedSongs: [Song] {
        if let folderPath {
            return library.songs.filter { ($0.path as NSString).deletingLastPathComponent == folderPath }
        }
        if let genreFilter {
            if genreFilter == LibraryBrowse.untaggedGenre {
                return library.songs.filter { Genres.parse($0.genre).isEmpty }
            }
            let target = SectionSearch.key(genreFilter)
            return library.songs.filter { Genres.parse($0.genre).contains { SectionSearch.key($0) == target } }
        }
        if let yearFilter {
            return library.songs.filter { $0.year == yearFilter }
        }
        if let composerFilter {
            if composerFilter.isEmpty {
                return library.songs.filter { ($0.composer ?? "").trimmed.isEmpty }
            }
            let target = SectionSearch.key(composerFilter)
            return library.songs.filter {
                let c = ($0.composer ?? "").trimmed
                return !c.isEmpty && SectionSearch.key(c) == target
            }
        }
        switch category {
        case .favorites: return library.favorites
        case .mostPlayed: return library.songs.filter { (library.browseFacts[$0.id]?.plays ?? 0) > 0 }
        case .recentlyPlayed: return library.songs.filter { (library.browseFacts[$0.id]?.lastPlayedAt ?? 0) > 0 }
        case .topRated: return library.songs.filter { $0.rating >= 4 || ($0.rating == 0 && $0.isFavorite) }
        case .lowRated: return library.songs.filter { $0.rating == 1 || $0.rating == 2 }
        case .long: return library.songs.filter { $0.durationMs >= 300_000 }
        default: return library.songs
        }
    }
    private var title: String {
        if let folderPath {
            let name = (folderPath as NSString).lastPathComponent
            return name.isEmpty ? "Music folder" : name
        }
        if let genreFilter {
            return genreFilter == LibraryBrowse.untaggedGenre ? L("Untagged") : genreFilter
        }
        if let yearFilter {
            return yearFilter > 0 ? String(yearFilter) : L("Unknown year")
        }
        if let composerFilter {
            return composerFilter.isEmpty ? L("Unknown composer") : composerFilter
        }
        return category.title
    }
    private var headerIcon: String {
        if folderPath != nil { return "folder" }
        if genreFilter != nil { return "guitars" }
        if yearFilter != nil { return "calendar" }
        if composerFilter != nil { return "music.quarternote.3" }
        return category.icon
    }
    private var hasFilters: Bool { added != .any || !genre.isEmpty || mood != .all || !format.isEmpty }
    private var request: SongBrowseRequest {
        let now = LibraryDatabase.now()
        let facts = library.browseFacts
        let songs = added == .any ? scopedSongs : scopedSongs.filter { added.contains(facts[$0.id]?.addedAt ?? $0.dateModified, now: now) }
        return SongBrowseRequest(songs: songs, facts: facts, query: query,
                                 sort: LibrarySort(rawValue: sort) ?? .title, genre: genre, mood: mood, format: format)
    }
    private var selectedSongs: [Song] {
        SongBrowseRequest(songs: scopedSongs.filter { selected.contains($0.id) }, facts: library.browseFacts,
                          query: "", sort: LibrarySort(rawValue: sort) ?? .title).results()
    }

    private struct BrowseTaskKey: Equatable {
        let contentRevision: Int
        let statsRevision: Int
        let folderPath: String?
        let genreFilter: String?
        let yearFilter: Int?
        let composerFilter: String?
        let category: LibraryCategory
        let sort: String
        let query: String
        let added: SongAddedPeriod
        let genre: String
        let mood: LibraryMood
        let format: String
    }

    private var browseTaskKey: BrowseTaskKey {
        let needsStats = category == .mostPlayed || category == .recentlyPlayed
            || sort == LibrarySort.recentlyAdded.rawValue
            || sort == LibrarySort.recentlyPlayed.rawValue
            || sort == LibrarySort.mostPlayed.rawValue
            || added != .any
        return BrowseTaskKey(
            contentRevision: library.contentRevision,
            statsRevision: needsStats ? library.statsRevision : 0,
            folderPath: folderPath,
            genreFilter: genreFilter,
            yearFilter: yearFilter,
            composerFilter: composerFilter,
            category: category,
            sort: sort,
            query: query,
            added: added,
            genre: genre,
            mood: mood,
            format: format
        )
    }

    private var precomputedMatch: LibraryStore.CachedAllSongs? {
        guard !hasExplicitSubfilter, (category == .songs || category == .recentlyAdded), !hasFilters, query.trimmed.isEmpty else { return nil }
        let sortMode = LibrarySort(rawValue: sort) ?? .title
        return library.cachedAllSongs(for: sortMode)
    }

    var body: some View {
        let precomputed = precomputedMatch
        let effectiveSongs = results ?? precomputed?.songs
        let effectiveRows = !rows.isEmpty ? rows : (precomputed?.rows ?? [])
        let effectiveAnchors = !indexAnchors.isEmpty ? indexAnchors : (precomputed?.anchors ?? [:])
        let sortMode = LibrarySort(rawValue: sort) ?? .title
        let showsAlphabet = sortMode.supportsAlphabetIndex && effectiveRows.count >= 8 && effectiveAnchors.count > 1
        let showsSectionHeaders = sortMode.supportsAlphabetIndex && query.trimmed.isEmpty && !effectiveRows.isEmpty
        let songActions = router.songActions(actions, source: playbackSource)
        let artworkVersion = ArtworkChangeBroker.shared.version

        ZStack(alignment: .bottomTrailing) {
            NativeSongTableView(
                rows: effectiveRows,
                currentSongID: player.currentSongID,
                highlightedSongID: router.highlightedSongID,
                selecting: selecting,
                selectedIDs: selected,
                showsFileDetails: true,
                showsAlphabetPadding: showsAlphabet,
                showsSectionHeaders: showsSectionHeaders,
                emptyMessage: scopedSongs.isEmpty ? L("No songs found.") : L("No songs match these filters."),
                emptyIcon: "music.note",
                isLoading: effectiveSongs == nil,
                searchPresented: showsSearch,
                palette: palette,
                colorScheme: colorScheme,
                artworkChangeVersion: artworkVersion,
                scrollHandle: scrollHandle,
                actions: songActions,
                accessibilityIdentifier: "songsPage",
                onTapSong: { index, song in
                    dismissSearchKeyboard()
                    SearchHistoryStore.shared.remember(query, in: "songs")
                    if player.currentSongID != song.id {
                        if !query.trimmed.isEmpty && settings.continuousPlayback {
                            let resolved = ContinuousPlayback.queue(startingAt: song, allSongs: library.songs, facts: library.browseFacts)
                            actions.play(resolved.songs, startIndex: resolved.startIndex, origin: nil, source: .library)
                        } else {
                            let list = effectiveSongs ?? scopedSongs
                            let startIndex = (list.indices.contains(index) && list[index].id == song.id)
                                ? index
                                : (list.firstIndex(where: { $0.id == song.id }) ?? 0)
                            if !list.isEmpty {
                                actions.play(list, startIndex: startIndex, origin: nil, source: playbackSource)
                            }
                        }
                    } else if !player.state.isPlaying {
                        player.play()
                    }
                    router.openPlayer()
                },
                onToggleSelect: { song in
                    if selected.contains(song.id) { selected.remove(song.id) }
                    else { selected.insert(song.id) }
                },
                onRefresh: { library.scan(force: true) }
            ) {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    header
                    if showsFilters || hasFilters { filters }
                    if selecting { selectionActions }
                    if category == .recentlyPlayed { recentCollections }
                    if let effectiveSongs, (hasFilters || !query.trimmed.isEmpty) {
                        Text(effectiveSongs.count == 1 ? L("1 match") : L("%d matches", effectiveSongs.count))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Spacing.gutter)
                    }
                }
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.xs)
            }
            .ignoresSafeArea()

            if showsAlphabet {
                AlphabetIndexView(anchors: effectiveAnchors, reversed: sortMode == .titleDescending, scrollHandle: scrollHandle) { rowIndex in
                    scrollHandle.scrollToRow?(rowIndex, .top, false)
                }
            }
        }
        .tracksLibraryScrolling(usesUIKit: true)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showsSearch ? .hidden : .visible, for: .navigationBar)
        .onChange(of: router.showsNowPlaying) { _, shown in if shown { dismissSearchKeyboard() } }
        .task(id: browseTaskKey) {
            let sortMode = LibrarySort(rawValue: sort) ?? .title
            if let cached = precomputedMatch {
                results = cached.songs
                rows = cached.rows
                indexAnchors = cached.anchors
                let initialURLs = cached.rows.prefix(20).map(\.thumbnailURL)
                ArtworkLoader.shared.prefetch(urls: initialURLs, maxPixels: 144)
                return
            }
            let snapshot = request
            let albumCovers = library.albumCoverSong
            let albumsMap = Dictionary(library.albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let canCacheAllSongs = !hasExplicitSubfilter && (category == .songs || category == .recentlyAdded) && !hasFilters && snapshot.query.trimmed.isEmpty
            if !snapshot.query.isEmpty { try? await Task.sleep(for: .milliseconds(30)) }
            guard !Task.isCancelled else { return }
            let updated = await Task.detached(priority: .userInitiated) { () -> ([Song], [NativeSongRow], [String: Int]) in
                let sorted = snapshot.results()
                let builtRows = sorted.map { song in
                    let thumb = LibraryStore.thumbnailURL(for: song, albumsById: albumsMap, albumCoverSong: albumCovers)
                    let letter: String
                    switch sortMode {
                    case .artist: letter = SongAlphabet.key(song.artist)
                    case .album: letter = SongAlphabet.key(song.album)
                    default: letter = SongAlphabet.key(song.title)
                    }
                    return NativeSongRow.build(song: song, thumbnailURL: thumb, sectionLetter: letter)
                }
                let anchors: [String: Int]
                if !snapshot.query.trimmed.isEmpty || !sortMode.supportsAlphabetIndex {
                    anchors = [:]
                } else {
                    switch sortMode {
                    case .artist: anchors = SongAlphabet.indexAnchors(sorted, title: \.artist)
                    case .album: anchors = SongAlphabet.indexAnchors(sorted, title: \.album)
                    default: anchors = SongAlphabet.indexAnchors(sorted, title: \.title)
                    }
                }
                return (sorted, builtRows, anchors)
            }.value
            guard !Task.isCancelled else { return }
            results = updated.0
            rows = updated.1
            indexAnchors = updated.2
            if canCacheAllSongs {
                library.storeCachedAllSongs(.init(sortRaw: sortMode.rawValue, songs: updated.0, rows: updated.1, anchors: updated.2))
            }
            let initialURLs = updated.1.prefix(20).map(\.thumbnailURL)
            ArtworkLoader.shared.prefetch(urls: initialURLs, maxPixels: 144)
        }
        .task(id: showsFilters || hasFilters) {
            guard showsFilters || hasFilters else { return }
            let songs = scopedSongs
            let computed = await Task.detached(priority: .utility) {
                (LibraryBrowse.genres(in: songs), LibraryBrowse.formats(in: songs))
            }.value
            guard !Task.isCancelled else { return }
            genres = computed.0
            formats = computed.1
        }
        .task(id: readyRevealRequest) {
            guard let reveal = readyRevealRequest else { return }
            defer {
                if !Task.isCancelled, router.songReveal?.id == reveal.id {
                    router.highlightedSongID = nil
                    router.songReveal = nil
                }
            }
            do {
                try await Task.sleep(for: .milliseconds(60))
                let activeRows = !rows.isEmpty ? rows : (precomputedMatch?.rows ?? [])
                if let idx = activeRows.firstIndex(where: { $0.song.id == reveal.songID }) {
                    scrollHandle.scrollToRow?(idx, .middle, false)
                }
                router.completeSongReveal(reveal)
                try await Task.sleep(for: .seconds(PlayerButtonConstants.highlightSeconds
                    + (reveal.dismissesPlayer ? PlayerMotionTiming.duration : 0)))
            } catch {}
        }
        .onChange(of: library.songs) { _, songs in
            if !selected.isEmpty { selected.formIntersection(Set(songs.map(\.id))) }
        }
        .alert("Delete \(countLabel(pendingDeletion.count, "song")) from device?", isPresented: $confirmsDeletion) {
            Button(L("Delete from device"), role: .destructive) {
                let deleted = actions.deleteFromDevice(pendingDeletion)
                selected.subtract(deleted)
                pendingDeletion = []
                if selected.isEmpty { selecting = false }
            }
            Button(L("Cancel"), role: .cancel) { pendingDeletion = [] }
        } message: {
            Text("This permanently removes the selected audio files from amp, Files, the library and playlists. It cannot be undone. Separate copies elsewhere are kept.")
        }
    }

    private var playbackSource: PlaybackSource {
        switch category {
        case .favorites: .favorites
        case .mostPlayed: .smartPlaylist(SmartPlaylist.mostPlayed.rawValue)
        case .recentlyPlayed: .smartPlaylist(SmartPlaylist.recentlyPlayed.rawValue)
        case .recentlyAdded: .smartPlaylist(SmartPlaylist.recentlyAdded.rawValue)
        default: .library
        }
    }

    private var header: some View {
        CategoryHeader(
            title: title,
            icon: headerIcon,
            count: (results ?? scopedSongs).count,
            selecting: selecting,
            shuffle: { dismissSearchKeyboard(); actions.playShuffled(results ?? [], source: playbackSource) },
            play: { dismissSearchKeyboard(); actions.playInOrder(results ?? [], source: playbackSource) },
            search: openSearch,
            select: { selecting.toggle(); if !selecting { selected.removeAll() } },
            options: {
                Picker(L("Sort by"), selection: $sort) {
                    ForEach(LibrarySort.songs, id: \.rawValue) { Text(L($0.label)).tag($0.rawValue) }
                }
                Divider()
                Button(showsFilters ? L("Hide filters") : L("Show filters"), systemImage: "line.3.horizontal.decrease") {
                    showsFilters.toggle()
                }
                .accessibilityIdentifier("songsShowFilters")
                if hasFilters {
                    Button(L("Clear filters"), systemImage: "xmark.circle", role: .destructive) {
                        added = .any; genre = ""; mood = .all; format = ""
                    }
                    .accessibilityIdentifier("songsClearFilters")
                }
                Divider()
                Button(L("Import music"), systemImage: "plus") { router.showsImporter = true }
            },
            isSearching: showsSearch,
            filtersActive: showsFilters || hasFilters,
            searchContent: { namespace in
                VStack(spacing: Spacing.sm) {
                    GlassSearchField(text: $query, prompt: L("Search songs"), focused: $searchFocused,
                                     close: closeSearch, identifier: "sectionSearchField", historyScope: "songs", morphNamespace: namespace)
                    if query.trimmed.isEmpty {
                        RecentSearchesView(scope: "songs") { query = $0; searchFocused = true }
                    }
                }
                .task { searchFocused = true }
            }
        )
    }

    @ViewBuilder private var recentCollections: some View {
        if !library.recentAlbums.isEmpty {
            Shelf(title: "Recently played albums") {
                ForEach(library.recentAlbums) { album in
                    AlbumTile(album: album) { router.open(.album(album.id)) }.frame(width: ArtworkSize.shelf)
                }
            }
        }
        if !library.recentPlaylists.isEmpty {
            Shelf(title: "Recently played playlists") {
                ForEach(library.recentPlaylists) { playlist in
                    PlaylistTile(playlist: playlist) { router.open(.playlist(playlist.id)) }.frame(width: ArtworkSize.shelf)
                }
            }
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassGroup(spacing: Spacing.xs, enabled: settings.glassEnabled) {
                HStack(spacing: Spacing.xs) {
                    Menu {
                        Picker(L("Sort by"), selection: $sort) {
                            ForEach(LibrarySort.songs, id: \.rawValue) { Text(L($0.label)).tag($0.rawValue) }
                        }
                    } label: {
                        SongsFilterLabel(title: L((LibrarySort(rawValue: sort) ?? .title).shortLabel), symbol: "arrow.up.arrow.down", active: false)
                    }
                    Menu {
                        Picker(L("Date added"), selection: $added) {
                            ForEach(SongAddedPeriod.allCases) { Text($0.description).tag($0) }
                        }
                    } label: { SongsFilterLabel(title: added.label, symbol: "calendar.badge.clock", active: added != .any) }
                    Menu {
                        Picker(L("Format"), selection: $format) {
                            Text(L("All formats")).tag("")
                            Text(L("Lossless")).tag(LibraryBrowse.losslessFormat)
                            ForEach(formats, id: \.self) { Text($0).tag($0) }
                        }
                    } label: { SongsFilterLabel(title: formatTitle, symbol: "waveform", active: !format.isEmpty) }
                    .accessibilityIdentifier("songsFormatFilter")
                    Menu {
                        Picker(L("Genre"), selection: $genre) {
                            Text(L("All genres")).tag("")
                            Text(L("Untagged")).tag(LibraryBrowse.untaggedGenre)
                            ForEach(genres, id: \.self) { Text($0).tag(SectionSearch.key($0)) }
                        }
                    } label: { SongsFilterLabel(title: genreTitle, symbol: "guitars", active: !genre.isEmpty) }
                    .accessibilityIdentifier("songsGenreFilter")
                    Menu {
                        Picker(L("Mood"), selection: $mood) {
                            ForEach(LibraryMood.allCases, id: \.rawValue) { Text($0 == .all ? L("All moods") : $0.label).tag($0) }
                        }
                    } label: { SongsFilterLabel(title: mood == .all ? L("Mood") : mood.label, symbol: "sparkles", active: mood != .all) }
                    if hasFilters {
                        Button {
                            added = .any; genre = ""; mood = .all; format = ""
                        } label: {
                            Label(L("Clear filters"), systemImage: "xmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primary)
                                .padding(.horizontal, Spacing.md)
                                .frame(minHeight: 38)
                                .glassCapsule(enabled: settings.glassEnabled, interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.gutter)
            }
        }
    }

    private var genreTitle: String {
        genre.isEmpty ? L("Genre") : genre == LibraryBrowse.untaggedGenre ? L("Untagged")
            : genres.first { SectionSearch.key($0) == genre } ?? L("Genre")
    }

    private var formatTitle: String {
        format.isEmpty ? L("Format") : format == LibraryBrowse.losslessFormat ? L("Lossless") : format
    }

    private var selectionActions: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("\(selected.count) selected").font(.headline)
            HStack {
                Button("Select all") { selected.formUnion((results ?? []).map(\.id)) }
                Button("Clear") { selected.removeAll() }
            }.buttonStyle(.bordered)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Button {
                        SearchHistoryStore.shared.remember(query, in: "songs")
                        router.songsForPlaylist = selectedSongs
                    } label: { Label("Add to playlist", systemImage: "text.badge.plus") }
                    .accessibilityIdentifier("songsAddToPlaylist")
                    Button {
                        SearchHistoryStore.shared.remember(query, in: "songs")
                        router.editTags(selectedSongs)
                    } label: { Label(L("Edit tags"), systemImage: "pencil") }
                    .accessibilityIdentifier("songsEditTagsSelected")
                    Button(role: .destructive) {
                        pendingDeletion = selectedSongs
                        confirmsDeletion = true
                    } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("songsDeleteSelected")
                }
                .buttonStyle(.bordered)
                .disabled(selectedSongs.isEmpty)
            }
        }.padding(.horizontal, Spacing.gutter)
    }

    private func dismissSearchKeyboard() {
        searchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func openSearch() {
        withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = true }
        searchFocused = true
    }

    private func closeSearch() {
        dismissSearchKeyboard()
        query = ""
        withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = false }
    }
}
