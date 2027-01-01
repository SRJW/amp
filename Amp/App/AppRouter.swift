import SwiftUI
import Observation

/// The primary destinations of the bottom navigation bar.
enum LibrarySection: String, CaseIterable, Identifiable {
    case home, library, settings, search
    var id: String { rawValue }

    var label: String {
        switch self {
        case .home: "Home"
        case .library: "Library"
        case .settings: "Settings"
        case .search: "Search"
        }
    }

    var icon: String {
        switch self {
        case .home: "house"
        case .library: "music.note.square.stack"
        case .settings: "gearshape"
        case .search: "magnifyingglass"
        }
    }

    var selectedIcon: String {
        switch self {
        case .home: "house.fill"
        case .library: "music.note.square.stack.fill"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }
}

/// The full shelves the Library overview opens with "More".
enum LibraryShelf: String, Hashable {
    case playlists, favorites, artists

    var label: String {
        switch self {
        case .playlists: "Playlists"
        case .favorites: "Favorites"
        case .artists: "Artists"
        }
    }
}

/// Tools opened from the anchored bottom menu.
enum Tool: String, CaseIterable, Identifiable, Hashable {
    case soundCapsule, equalizer, autoFixTags, libraryBuilder, artworkFetcher, wifiTransfer, settings
    var id: String { rawValue }

    var label: String {
        switch self {
        case .soundCapsule: "Sound Capsule"
        case .equalizer: "Equalizer"
        case .autoFixTags: "Auto Fix Tags"
        case .libraryBuilder: "Library Builder"
        case .artworkFetcher: "Artwork Fetcher"
        case .wifiTransfer: "Wi-Fi Transfer"
        case .settings: "Settings"
        }
    }

    var icon: String {
        switch self {
        case .soundCapsule: "chart.bar.xaxis"
        case .equalizer: "slider.vertical.3"
        case .autoFixTags: "wand.and.stars"
        case .libraryBuilder: "folder"
        case .artworkFetcher: "photo.on.rectangle.angled"
        case .wifiTransfer: "wifi"
        case .settings: "gearshape"
        }
    }
}

enum HomeCollectionDestination: Hashable {
    case favoriteSongs
    case heavyRotation
    case recentlyAdded
    case genreMix(String)
    case moodMix(LibraryMood)
    case favoriteAlbums

    var zoomSourceID: String {
        switch self {
        case .favoriteSongs: "home.favoriteSongs"
        case .heavyRotation: "home.heavyRotation"
        case .recentlyAdded: "home.recentlyAdded"
        case .genreMix(let genre): "home.genre.\(genre)"
        case .moodMix(let mood): "home.mood.\(mood.rawValue)"
        case .favoriteAlbums: "home.favoriteAlbums"
        }
    }
}

/// A page pushed inside a section.
enum Route: Hashable {
    case album(Int64)
    case artist(Int64)
    case playlist(Int64)
    case radio(RadioSeed)
    case shelf(LibraryShelf)
    case homeCollection(HomeCollectionDestination)
    case allSongs
    case category(LibraryCategory)
    case songFolder(String)
    case folderHierarchy(String)
    case genreSongs(String)
    case yearSongs(Int)
    case composerSongs(String)
    case tool(Tool)
    case settingsPage(SettingsPageRoute)
    case transitionStudio(CollectionRef)
}

struct TagEditBatch: Identifiable, Equatable {
    let songs: [Song]
    var album: Album? = nil
    var id: [Int64] { songs.map(\.id) }
}

/// Where the app is: the section, each section's own back stack, and what is presented on top.
@MainActor
@Observable
final class AppRouter {
    var section: LibrarySection = .home
    var paths: [LibrarySection: NavigationPath] = Dictionary(uniqueKeysWithValues: LibrarySection.allCases.map { ($0, NavigationPath()) })
    var scrollToTopRequests: [LibrarySection: Int] = [:]
    var showsSearch: Bool {
        get { section == .search }
        set { if newValue { activate(.search) } }
    }
    var showsAddMusic = false
    var showsImporter = false
    var showsNowPlaying = false
    var showsLyrics = false
    var presentedTool: Tool?
    var toolPath = NavigationPath()
    var songsForPlaylist: [Song]?
    var songForDetails: Song?
    /// The song whose tags are being edited by hand.
    var songForTagEdit: Song?
    /// Multiple songs selected for batch tag editing.
    var tagEditBatch: TagEditBatch?
    var songToShare: PreparedAudioShare?
    var songReveal: SongRevealRequest?
    /// A title tap must reveal an unfiltered All Songs view even when that route is already open.
    var allSongsRevealID = UUID()
    var highlightedSongID: Int64?
    var showsNewPlaylist = false
    var playerHasArtwork = true
    var playerStatusBarScheme: ColorScheme?
    var playerStatusBarReady = false

    func editTags(_ songs: [Song], album: Album? = nil) {
        guard !songs.isEmpty else { return }
        if songs.count == 1, let only = songs.first {
            songForTagEdit = only
        } else {
            tagEditBatch = TagEditBatch(songs: songs, album: album)
        }
    }

    func open(_ route: Route) {
        if presentedTool != nil { toolPath.append(route) }
        else { paths[section, default: NavigationPath()].append(route) }
    }

    func open(_ tool: Tool) {
        if tool == .settings {
            presentedTool = nil
            showsNowPlaying = false
            activate(.settings)
        } else if tool == .equalizer && !showsNowPlaying && presentedTool == nil && section == .settings {
            open(.tool(.equalizer))
        } else {
            toolPath = NavigationPath()
            presentedTool = tool
        }
    }

    func activate(_ target: LibrarySection) {
        let reselectingVisibleSection = section == target && presentedTool == nil && !showsNowPlaying
        songReveal = nil
        highlightedSongID = nil
        presentedTool = nil
        showsLyrics = false
        showsNowPlaying = false
        if target == .library || reselectingVisibleSection {
            select(target)
        } else {
            section = target
        }
    }

    func openPlayer() {
        songReveal = nil
        highlightedSongID = nil
        presentedTool = nil
        showsNowPlaying = true
    }

    /// A tab always opens its root. Reselecting it also scrolls that root back to the top.
    func select(_ target: LibrarySection) {
        presentedTool = nil
        let reselecting = target == section
        paths[target] = NavigationPath()
        section = target
        if reselecting { scrollToTopRequests[target, default: 0] += 1 }
    }

    /// Dismisses Now Playing / overlays and reliably navigates the Library NavigationStack to [route].
    func navigateFromPlayer(to route: Route) {
        var noAnim = Transaction(animation: nil)
        noAnim.disablesAnimations = true
        withTransaction(noAnim) {
            presentedTool = nil
            showsSearch = false
            showsLyrics = false
            section = .library
            paths[.library] = NavigationPath([route])
        }
        showsNowPlaying = false
    }

    func binding(for section: LibrarySection) -> Binding<NavigationPath> {
        Binding(get: { self.paths[section] ?? NavigationPath() }, set: { self.paths[section] = $0 })
    }

    func reveal(_ source: PlaybackSource) {
        let destination: Route?
        switch source {
        case .album(let id): section = .library; destination = .album(id)
        case .playlist(let id): section = .library; destination = .playlist(id)
        case .artist(let id): section = .library; destination = .artist(id)
        case .smartPlaylist(let title):
            section = .library
            let category: LibraryCategory = title == SmartPlaylist.mostPlayed.rawValue ? .mostPlayed : title == SmartPlaylist.recentlyAdded.rawValue ? .recentlyAdded : .recentlyPlayed
            destination = .category(category)
        case .library: section = .library; destination = .allSongs
        case .favorites: section = .library; destination = .shelf(.favorites)
        case .vybe: section = .library; destination = .allSongs
        }
        paths[section] = destination.map { NavigationPath([$0]) } ?? NavigationPath()
        showsSearch = false
        showsNowPlaying = false
    }

    /// Resolve the current database entry before navigating; never alter playback.
    @discardableResult
    func revealSong(_ song: Song, album: Bool, source: PlaybackSource?, library: LibraryStore) -> Bool {
        let dismissesPlayer = showsNowPlaying
        showsSearch = false
        songReveal = nil
        highlightedSongID = nil
        var preparation = Transaction(animation: nil)
        preparation.disablesAnimations = true
        withTransaction(preparation) { select(.library) }
        guard let current = library.songs.first(where: { $0.id == song.id }),
              PreparedAudioShare.available(current.url) else {
            showsNowPlaying = false
            return false
        }
        let destination: Route
        if !album {
            allSongsRevealID = UUID()
            destination = .allSongs
        } else if !current.album.trimmed.isEmpty, current.album != unknownAlbum,
           library.album(current.albumId) != nil {
            destination = .album(current.albumId)
        } else {
            destination = .songFolder((current.path as NSString).deletingLastPathComponent)
        }
        songReveal = SongRevealRequest(songID: current.id, destination: destination, dismissesPlayer: dismissesPlayer)
        withTransaction(preparation) { open(destination) }
        return true
    }

    /// Reveal only after the existing list has mounted and positioned the exact file.
    func completeSongReveal(_ request: SongRevealRequest) {
        guard songReveal?.id == request.id, section == .library else { return }
        highlightedSongID = request.songID
        if request.dismissesPlayer { showsNowPlaying = false }
    }

    func share(_ song: Song, actions: LibraryActions) {
        guard PreparedAudioShare.available(song.url) else {
            actions.show(PlayerButtonConstants.shareFailed)
            return
        }
        let source = song.url
        Task { @MainActor [weak self] in
            do {
                let copy = try await Task.detached(priority: .userInitiated) { try PreparedAudioShare.prepare(source) }.value
                guard let self else { copy.remove(); return }
                self.songToShare?.remove()
                self.songToShare = copy
            } catch {
                actions.show(PlayerButtonConstants.shareFailed)
            }
        }
    }

    func songActions(_ actions: LibraryActions, source: PlaybackSource? = nil) -> SongActions {
        SongActions(
            toggleFavorite: { actions.toggleFavorite($0) },
            playNext: { actions.playNext($0, source: source) },
            addToQueue: { actions.addToQueue($0, source: source) },
            startRadio: { [weak self] song in
                guard let self else { return }
                self.open(.radio(.song(song.id)))
            },
            addToPlaylist: { [weak self] song in self?.songsForPlaylist = [song] },
            setRating: { actions.setRating($0, rating: $1) },
            share: { [weak self] song in self?.share(song, actions: actions) },
            goToAlbum: { [weak self] song in
                guard let self, song.albumId != 0 else { return }
                self.navigateFromPlayer(to: .album(song.albumId))
            },
            goToArtist: { [weak self] song in
                guard let self, song.artistId != 0 else { return }
                self.navigateFromPlayer(to: .artist(song.artistId))
            },
            viewDetails: { [weak self] song in self?.songForDetails = song },
            editTags: { [weak self] song in self?.songForTagEdit = song },
            fixTags: { song in actions.fixTags([song]) },
            deleteFromDevice: { actions.songPendingDeletion = $0 }
        )
    }
}
