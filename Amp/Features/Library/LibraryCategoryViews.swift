import SwiftUI
import UniformTypeIdentifiers

// MARK: - Folders Hierarchy

struct FolderHierarchyNode: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let recursiveSongCount: Int
    let subfolderCount: Int
}

enum FolderHierarchyBuilder {
    static func commonRoot(of songs: [Song]) -> String {
        let dirs = Set(songs.map { ($0.path as NSString).deletingLastPathComponent }).filter { !$0.isEmpty }
        guard let first = dirs.first else { return "" }
        var prefix = (first as NSString).pathComponents
        for dir in dirs.dropFirst() {
            let comps = (dir as NSString).pathComponents
            var common = 0
            while common < prefix.count && common < comps.count && prefix[common] == comps[common] {
                common += 1
            }
            prefix = Array(prefix.prefix(common))
        }
        return prefix.isEmpty ? "" : NSString.path(withComponents: prefix)
    }

    static func children(at path: String, songs: [Song]) -> (folders: [FolderHierarchyNode], directSongs: [Song], subtreeSongs: [Song]) {
        let baseComps = (path as NSString).pathComponents
        var subfolderSongs: [String: [Song]] = [:]
        var direct: [Song] = []
        var subtree: [Song] = []

        for song in songs {
            let dir = (song.path as NSString).deletingLastPathComponent
            let comps = (dir as NSString).pathComponents
            let matchesBase = baseComps.isEmpty || (comps.count >= baseComps.count && Array(comps.prefix(baseComps.count)) == baseComps)
            guard matchesBase else { continue }
            subtree.append(song)
            if comps.count == baseComps.count {
                direct.append(song)
            } else {
                let childComps = Array(comps.prefix(baseComps.count + 1))
                let childPath = NSString.path(withComponents: childComps)
                subfolderSongs[childPath, default: []].append(song)
            }
        }

        let nodes = subfolderSongs.map { childPath, childList -> FolderHierarchyNode in
            let childComps = (childPath as NSString).pathComponents
            let nestedDirs = Set(childList.map { ($0.path as NSString).deletingLastPathComponent })
                .filter { ($0 as NSString).pathComponents.count > childComps.count }
            return FolderHierarchyNode(
                name: childComps.last ?? childPath,
                path: childPath,
                recursiveSongCount: childList.count,
                subfolderCount: nestedDirs.count
            )
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        return (nodes, direct, subtree)
    }
}

struct FolderHierarchyView: View {
    var folderPath: String? = nil
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(PlayerController.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("library.foldersHierarchy.sort") private var sortRaw = LibrarySort.title.rawValue
    @State private var query = ""
    @State private var showsSearch = false
    @State private var selecting = false
    @State private var selected = Set<Int64>()
    @State private var searchFocused = false

    private var activePath: String {
        folderPath ?? FolderHierarchyBuilder.commonRoot(of: library.songs)
    }

    private var title: String {
        guard let folderPath else { return LibraryCategory.foldersHierarchy.title }
        let leaf = (folderPath as NSString).lastPathComponent
        return leaf.isEmpty ? L("Folders") : leaf
    }

    private var sortMode: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .title }

    var body: some View {
        let content = FolderHierarchyBuilder.children(at: activePath, songs: library.songs)
        let match = SectionSearch(query)
        let folders = match.isEmpty
            ? (sortMode == .titleDescending ? Array(content.folders.reversed()) : content.folders)
            : content.folders.filter { match.score(primary: $0.name, secondary: [$0.path]) > 0 }
        let directSongs = SongBrowseRequest(songs: content.directSongs, facts: library.browseFacts, query: query, sort: sortMode).results()
        let subtreeSongs = SongBrowseRequest(songs: content.subtreeSongs, facts: library.browseFacts, query: query, sort: sortMode).results()
        let actionsMap = router.songActions(actions, source: .library)

        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                CategoryHeader(
                    title: title,
                    icon: folderPath == nil ? LibraryCategory.foldersHierarchy.icon : "folder",
                    count: subtreeSongs.count,
                    selecting: selecting,
                    shuffle: { searchFocused = false; actions.playShuffled(subtreeSongs) },
                    play: { searchFocused = false; actions.playInOrder(subtreeSongs) },
                    search: {
                        withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = true }
                        searchFocused = true
                    },
                    select: { selecting.toggle(); if !selecting { selected.removeAll() } },
                    options: {
                        Picker(L("Sort by"), selection: $sortRaw) {
                            ForEach([LibrarySort.title, .titleDescending, .recentlyAdded, .mostPlayed], id: \.rawValue) {
                                Text(L($0.label)).tag($0.rawValue)
                            }
                        }
                    },
                    isSearching: showsSearch,
                    searchContent: { namespace in
                        GlassSearchField(
                            text: $query,
                            prompt: L("Search folders or tracks"),
                            focused: $searchFocused,
                            close: {
                                searchFocused = false
                                query = ""
                                withAnimation(SearchPresentation.animation(reduceMotion: reduceMotion)) { showsSearch = false }
                            },
                            morphNamespace: namespace
                        )
                    }
                )

                if selecting {
                    SongSelectionBar(songs: directSongs.isEmpty ? subtreeSongs : directSongs, selected: $selected)
                }

                if folders.isEmpty && directSongs.isEmpty {
                    EmptyState(message: L("No folders or tracks found here."), systemImage: "folder")
                } else {
                    if !folders.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(folders) { node in
                                Button { router.open(.folderHierarchy(node.path)) } label: {
                                    HStack(spacing: Spacing.md) {
                                        Image(systemName: "folder.fill")
                                            .font(.title3)
                                            .foregroundStyle(palette.primary)
                                            .frame(width: 34)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(node.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(palette.onSurface)
                                                .lineLimit(1)
                                            Text(node.subfolderCount > 0
                                                 ? "\(countLabel(node.subfolderCount, "folder")) · \(countLabel(node.recursiveSongCount, "song"))"
                                                 : countLabel(node.recursiveSongCount, "song"))
                                                .font(.caption)
                                                .foregroundStyle(palette.onSurfaceVariant)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(palette.onSurfaceVariant.opacity(0.6))
                                    }
                                    .padding(.horizontal, Spacing.gutter)
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider().padding(.leading, Spacing.gutter + 34 + Spacing.md)
                            }
                        }
                    }

                    if !directSongs.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(directSongs.enumerated()), id: \.element.id) { index, song in
                                HStack(spacing: 0) {
                                    if selecting {
                                        Button {
                                            if selected.contains(song.id) { selected.remove(song.id) } else { selected.insert(song.id) }
                                        } label: {
                                            Image(systemName: selected.contains(song.id) ? "checkmark.circle.fill" : "circle")
                                                .font(.title3)
                                                .foregroundStyle(selected.contains(song.id) ? palette.primary : palette.onSurfaceVariant)
                                                .padding(.leading, Spacing.gutter)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    TrackRow(
                                        song: song,
                                        isCurrent: player.currentSongID == song.id,
                                        showsFileDetails: true,
                                        showsDivider: true,
                                        artworkURL: library.listThumbnailURL(for: song),
                                        actions: actionsMap,
                                        onTap: {
                                            if selecting {
                                                if selected.contains(song.id) { selected.remove(song.id) } else { selected.insert(song.id) }
                                            } else {
                                                if player.currentSongID != song.id {
                                                    actions.play(directSongs, startIndex: index, origin: nil, source: .library)
                                                } else if !player.state.isPlaying {
                                                    player.play()
                                                }
                                                router.openPlayer()
                                            }
                                        }
                                    )
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, Spacing.sm)
        }
        .refreshable { library.scan(force: true) }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showsSearch ? .hidden : .visible, for: .navigationBar)
    }
}

// MARK: - Queue

struct LibraryQueueView: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(\.palette) private var palette
    @State private var page = 0
    @State private var savingName = ""
    @State private var saving = false
    @State private var feedback: String?
    @State private var feedbackID = UUID()
    @State private var selecting = false
    @State private var selected: Set<Int64> = []

    var body: some View {
        let state = player.state
        VStack(spacing: 0) {
            Picker(L("Page"), selection: $page) {
                Text(L("Queue (%d)", state.queue.count)).tag(0)
                Text(L("History")).tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, Spacing.gutter)
            .padding(.vertical, Spacing.sm)

            HStack {
                Text(page == 0 ? L("Queue") : L("Session history"))
                    .font(.headline)
                    .foregroundStyle(palette.onSurface)
                Spacer()
                if page == 0 {
                    Menu {
                        Button {
                            selecting.toggle()
                            if !selecting { selected.removeAll() }
                        } label: { Label(selecting ? L("Done") : L("Select"), systemImage: selecting ? "checkmark.circle.fill" : "checklist") }
                            .disabled(state.queue.isEmpty)
                        Button {
                            if !player.shuffleUpcoming() { showFeedback(L("Fewer than two songs are coming up")) }
                        } label: { Label(L("Shuffle upcoming"), systemImage: "shuffle") }
                        Button { saving = true } label: { Label(L("Save as playlist"), systemImage: "square.and.arrow.down") }
                            .disabled(state.queue.isEmpty)
                        Button {
                            showFeedback(player.undoQueueRemoval() ? L("Removal undone") : L("Nothing to undo"))
                        } label: { Label(L("Undo removal"), systemImage: "arrow.uturn.backward") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .frame(width: 36, height: 36)
                    }
                }
            }
            .padding(.horizontal, Spacing.gutter)
            .padding(.bottom, Spacing.xs)

            if selecting && page == 0 {
                let queueSongs = state.queue.map(\.song)
                let chosen = queueSongs.filter { selected.contains($0.id) }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text("\(chosen.count) selected").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button(L("Select all")) { selected = Set(queueSongs.map(\.id)) }
                        Button(L("Clear")) { selected.removeAll() }
                        Button(L("Done")) {
                            selecting = false
                            selected.removeAll()
                        }
                    }
                    .font(.footnote)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            Button(L("Add to playlist"), systemImage: "text.badge.plus") { router.songsForPlaylist = chosen }
                            Button(L("Edit tags"), systemImage: "pencil") { router.editTags(chosen) }
                        }
                        .disabled(chosen.isEmpty)
                    }
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, Spacing.gutter)
                .padding(.bottom, Spacing.sm)
            }

            if page == 0 {
                queueList(state)
            } else {
                historyList(state)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .alert(L("Save queue as playlist"), isPresented: $saving) {
            TextField(L("Name"), text: $savingName)
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Save")) {
                actions.createPlaylist(savingName, songs: player.state.queue.map(\.song))
                savingName = ""
            }
        }
        .overlay(alignment: .bottom) {
            if let feedback {
                Toast(text: feedback)
                    .padding(.horizontal, Spacing.gutter)
                    .padding(.bottom, Spacing.md)
                    .allowsHitTesting(false)
            }
        }
        .task(id: feedbackID) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard !Task.isCancelled else { return }
            feedback = nil
        }
    }

    private func showFeedback(_ text: String) { feedback = text; feedbackID = UUID() }

    private func queueList(_ state: PlaybackState) -> some View {
        List {
            if state.queue.isEmpty {
                EmptyState(message: L("The playback queue is empty."), systemImage: "list.number")
                    .listRowBackground(palette.background)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(Array(state.queue.enumerated()), id: \.element.id) { index, entry in
                    Button {
                        if selecting {
                            if selected.contains(entry.song.id) { selected.remove(entry.song.id) }
                            else { selected.insert(entry.song.id) }
                        } else {
                            player.skipToQueueItem(index)
                            router.openPlayer()
                        }
                    } label: {
                        HStack(spacing: Spacing.sm) {
                            if selecting {
                                let isChosen = selected.contains(entry.song.id)
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(isChosen ? palette.primary : palette.onSurfaceVariant)
                            }
                            row(entry.song, highlighted: index == state.currentIndex)
                        }
                    }
                    .buttonStyle(.plain)
                    .opacity(index < state.currentIndex ? 0.55 : 1)
                    .listRowBackground(index == state.currentIndex ? palette.primary.opacity(0.08) : palette.background)
                }
                .onDelete { offsets in offsets.sorted(by: >).forEach { player.removeFromQueue($0) } }
                .onMove { source, destination in
                    guard let from = source.first else { return }
                    player.reorder(from: from, to: destination > from ? destination - 1 : destination)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant((selecting || state.queue.isEmpty) ? .inactive : .active))
    }

    private func historyList(_ state: PlaybackState) -> some View {
        List {
            if state.history.isEmpty {
                EmptyState(message: L("Songs you play this session show up here."), systemImage: "clock")
                    .listRowBackground(palette.background)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(state.history) { entry in
                    Button {
                        player.playFromHistory(entry.id)
                        router.openPlayer()
                    } label: {
                        row(entry.song, highlighted: false)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(palette.background)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func row(_ song: Song, highlighted: Bool) -> some View {
        HStack(spacing: Spacing.md) {
            SongArtworkView(song: song, maxPixels: 96)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title)
                    .foregroundStyle(highlighted ? palette.primary : palette.onSurface)
                    .fontWeight(highlighted ? .semibold : .regular)
                    .lineLimit(1)
                Text("\(song.artist) · \(song.album)")
                    .font(.caption)
                    .foregroundStyle(palette.onSurfaceVariant)
                    .lineLimit(1)
            }
            Spacer()
            Text(formatDuration(song.durationMs))
                .font(.caption)
                .foregroundStyle(palette.onSurfaceVariant)
        }
    }
}

// MARK: - Bookmarks

private struct BookmarkedTrack: Identifiable {
    let bookmark: TrackBookmark
    let song: Song
    var id: Int64 { bookmark.id }
}

struct LibraryBookmarksView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(AppRouter.self) private var router
    @Environment(\.palette) private var palette
    @State private var items: [BookmarkedTrack] = []
    @State private var query = ""
    @State private var renaming: TrackBookmark?
    @State private var labelText = ""

    var body: some View {
        let search = SectionSearch(query)
        let filtered = search.isEmpty ? items : items.filter {
            search.score(primary: $0.bookmark.label.isBlank ? $0.song.title : $0.bookmark.label,
                         secondary: [$0.song.title, $0.song.artist, $0.song.album]) > 0
        }

        List {
            if filtered.isEmpty {
                EmptyState(
                    message: items.isEmpty
                        ? L("No bookmarks yet. Open Now Playing and tap Bookmarks & A–B loop to save a spot.")
                        : L("No matching bookmarks."),
                    systemImage: LibraryCategory.bookmarks.icon
                )
                .listRowBackground(palette.background)
                .listRowSeparator(.hidden)
            } else {
                ForEach(filtered) { item in
                    Button {
                        openBookmark(item)
                    } label: {
                        HStack(spacing: Spacing.md) {
                            SongArtworkView(song: item.song, maxPixels: 96)
                                .frame(width: ArtworkSize.list, height: ArtworkSize.list)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.song.title)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(palette.onSurface)
                                    .lineLimit(1)
                                Text(item.song.artist)
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurfaceVariant)
                                    .lineLimit(1)
                                HStack(spacing: Spacing.xs) {
                                    Text(formatDuration(item.bookmark.positionMs))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(palette.primary)
                                    if !item.bookmark.label.isBlank {
                                        Text("· \(item.bookmark.label)")
                                            .font(.caption)
                                            .foregroundStyle(palette.onSurfaceVariant)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.caption)
                                .foregroundStyle(palette.primary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(palette.background)
                    .swipeActions {
                        Button(role: .destructive) { deleteBookmark(item.bookmark) } label: {
                            Label(L("Delete"), systemImage: "trash")
                        }
                        Button {
                            labelText = item.bookmark.label
                            renaming = item.bookmark
                        } label: {
                            Label(L("Rename"), systemImage: "pencil")
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: L("Search bookmarks"))
        .navigationTitle(L(LibraryCategory.bookmarks.title))
        .navigationBarTitleDisplayMode(.large)
        .task(id: library.contentRevision) { loadBookmarks() }
        .alert(L("Name bookmark"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("Name"), text: $labelText)
            Button(L("Cancel"), role: .cancel) {}
            Button(L("Save")) {
                if let target = renaming {
                    try? library.database.renameBookmark(id: target.id, label: labelText.trimmed)
                    loadBookmarks()
                }
            }
        }
    }

    private func loadBookmarks() {
        let songsById = Dictionary(library.songs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = (try? library.database.allBookmarks()) ?? []
        items = all.compactMap { bm in
            guard let song = songsById[bm.songId] else { return nil }
            return BookmarkedTrack(bookmark: bm, song: song)
        }
    }

    private func openBookmark(_ item: BookmarkedTrack) {
        if player.currentSongID != item.song.id {
            actions.play([item.song], startIndex: 0, origin: nil, source: .library)
        } else if !player.state.isPlaying {
            player.play()
        }
        player.seek(to: item.bookmark.positionMs)
        router.openPlayer()
    }

    private func deleteBookmark(_ bookmark: TrackBookmark) {
        do {
            try library.database.deleteBookmark(id: bookmark.id)
            items.removeAll { $0.id == bookmark.id }
        } catch {
            actions.show(L("Couldn't remove bookmark: %@", error.localizedDescription))
        }
    }
}

// MARK: - Streams

struct StreamsView: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryActions.self) private var actions
    @Environment(\.palette) private var palette
    @State private var store = StreamsStore.shared
    @State private var query = ""
    @State private var editorTarget: AudioStream?
    @State private var showingAddSheet = false
    @State private var nameInput = ""
    @State private var urlInput = ""
    @State private var importingFile = false

    private var playlistTypes: [UTType] {
        var types: [UTType] = [.plainText, .m3uPlaylist]
        if let pls = UTType(filenameExtension: "pls") { types.append(pls) }
        return types
    }

    var body: some View {
        let search = SectionSearch(query)
        let filtered = search.isEmpty ? store.streams : store.streams.filter {
            search.score(primary: $0.displayName, secondary: [$0.urlString]) > 0
        }

        List {
            if let active = player.activeStream {
                Section {
                    HStack(spacing: Spacing.md) {
                        ZStack {
                            RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
                                .fill(palette.primary.opacity(0.14))
                                .frame(width: 44, height: 44)
                            if player.streamBuffering {
                                ProgressView().tint(palette.primary)
                            } else {
                                Image(systemName: player.isStreamPlaying ? "speaker.wave.2.fill" : "antenna.radiowaves.left.and.right")
                                    .foregroundStyle(palette.primary)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(active.displayName)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(palette.onSurface)
                                .lineLimit(1)
                            Text(player.streamBuffering ? L("Buffering...") : (player.isStreamPlaying ? L("Playing live stream") : L("Paused")))
                                .font(.caption)
                                .foregroundStyle(palette.primary)
                        }
                        Spacer()
                        Button {
                            player.toggleStreamPlayPause()
                        } label: {
                            Image(systemName: player.isStreamPlaying || player.streamBuffering ? "pause.fill" : "play.fill")
                                .font(.title3)
                                .foregroundStyle(palette.primary)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        Button {
                            player.stopStream()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.body)
                                .foregroundStyle(palette.onSurfaceVariant)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(palette.primary.opacity(0.08))
            }

            if filtered.isEmpty {
                EmptyState(
                    message: store.streams.isEmpty
                        ? L("Add an internet radio or audio stream URL, or import an M3U / PLS file.")
                        : L("No matching streams."),
                    systemImage: LibraryCategory.streams.icon
                )
                .listRowBackground(palette.background)
                .listRowSeparator(.hidden)
            } else {
                ForEach(filtered) { stream in
                    let isActive = player.activeStream?.id == stream.id
                    Button {
                        player.playStream(stream)
                    } label: {
                        HStack(spacing: Spacing.md) {
                            Image(systemName: isActive && player.isStreamPlaying ? "speaker.wave.2.fill" : LibraryCategory.streams.icon)
                                .font(.title3)
                                .foregroundStyle(isActive ? palette.primary : palette.onSurfaceVariant)
                                .frame(width: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stream.displayName)
                                    .font(.body.weight(isActive ? .semibold : .regular))
                                    .foregroundStyle(isActive ? palette.primary : palette.onSurface)
                                    .lineLimit(1)
                                Text(stream.urlString)
                                    .font(.caption)
                                    .foregroundStyle(palette.onSurfaceVariant)
                                    .lineLimit(1)
                            }
                            Spacer()
                            if isActive {
                                Image(systemName: player.streamBuffering ? "hourglass" : (player.isStreamPlaying ? "pause.circle.fill" : "play.circle.fill"))
                                    .font(.title3)
                                    .foregroundStyle(palette.primary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(palette.background)
                    .swipeActions {
                        Button(role: .destructive) {
                            if player.activeStream?.id == stream.id { player.stopStream() }
                            store.delete(stream)
                        } label: { Label(L("Delete"), systemImage: "trash") }
                        Button {
                            editorTarget = stream
                            nameInput = stream.name
                            urlInput = stream.urlString
                            showingAddSheet = true
                        } label: { Label(L("Edit"), systemImage: "pencil") }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: L("Search streams"))
        .navigationTitle(L(LibraryCategory.streams.title))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { importingFile = true } label: {
                    Image(systemName: "square.and.arrow.down")
                }
                .accessibilityLabel(L("Import playlist file"))
                Button {
                    editorTarget = nil
                    nameInput = ""
                    urlInput = "https://"
                    showingAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(L("Add stream"))
            }
        }
        .onChange(of: player.streamError) { _, message in
            if let message { actions.show(message) }
        }
        .sheet(isPresented: $showingAddSheet) {
            NavigationStack {
                Form {
                    Section {
                        TextField(L("Station name"), text: $nameInput)
                        TextField("https://...", text: $urlInput)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } footer: {
                        Text(L("Supports direct MP3, AAC, HLS (.m3u8) audio stream URLs."))
                    }
                }
                .navigationTitle(editorTarget == nil ? L("Add stream") : L("Edit stream"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L("Cancel")) { showingAddSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L("Save")) {
                            let ok: Bool
                            if let target = editorTarget {
                                ok = store.update(target, name: nameInput, urlString: urlInput)
                            } else {
                                ok = store.add(name: nameInput, urlString: urlInput) != nil
                            }
                            if ok {
                                showingAddSheet = false
                            } else {
                                actions.show(L("Enter a valid http or https stream URL."))
                            }
                        }
                        .disabled(AudioStream(name: nameInput, urlString: urlInput, addedAt: 0).url == nil)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .nativeFileImporter(isPresented: $importingFile, allowedContentTypes: playlistTypes) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
                SystemDocumentPicker.removeTemporaryCopyIfNeeded(url)
            }
            if let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) {
                let added = store.importPlaylistText(text)
                actions.show(added > 0 ? L("Added %@", countLabel(added, "stream")) : L("No new valid streams found."))
            } else {
                actions.show(L("Couldn't read that playlist file."))
            }
        }
    }
}
