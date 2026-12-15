import Foundation
import Observation

/// What the library screens do with songs (Android's LibraryViewModel actions): play, queue,
/// favourite, Smart Radio. One-line results show as a toast ([message]).
@MainActor
@Observable
final class LibraryActions {
    /// The radio in the queue (for "New radio picks") and what it already suggested.
    struct RadioSession: Equatable {
        let seed: RadioSeed
        let startSongId: Int64
        let suggested: Set<Int64>
    }

    enum MessageKind { case info, liked, unliked }
    enum MessageText {
        static let liked = "Added to Favorites"
        static let unliked = "Removed from Favorites"
    }
    private(set) var messageKind: MessageKind = .info
    var songPendingDeletion: Song?
    var message: String?
    private(set) var messageID = UUID()
    private(set) var radio: RadioSession?

    private let database: LibraryDatabase
    private let player: PlayerController
    private let mixes: MixStore

    init(database: LibraryDatabase, player: PlayerController, mixes: MixStore) {
        self.database = database
        self.player = player
        self.mixes = mixes
    }

    func show(_ text: String, kind: MessageKind = .info) {
        messageKind = kind;
        messageID = UUID()
        message = text
    }

    func deleteFromDevice(_ song: Song) {
        do {
            try LibraryFileDeletion.remove(relativePath: song.path, in: LibraryPaths.musicFolder)
        } catch {
            show("Couldn't delete the file: \(error.localizedDescription)")
            return
        }
        player.removeDeletedSong(song.id)
        ArtworkLoader.shared.forget(path: song.url.path)
        do {
            try database.deleteSong(song)
            show("Deleted from device")
        } catch {
            show("File deleted. Refreshing the library: \(error.localizedDescription)")
        }
        AppServices.shared.library.scan(force: true)
    }

    /// Called only after the Songs screen confirms its captured selection.
    @discardableResult
    func deleteFromDevice(_ songs: [Song]) -> Set<Int64> {
        let result = LibraryFileDeletion.remove(relativePaths: songs.map(\.path), in: LibraryPaths.musicFolder)
        let removed = songs.filter { result.deleted.contains($0.path) }
        var refreshNeeded = false
        player.removeDeletedSongs(Set(removed.map(\.id)))
        for song in removed { ArtworkLoader.shared.forget(path: song.url.path) }
        if !removed.isEmpty {
            do {
                try database.db.transaction { for song in removed { try database.deleteSong(song) } }
            } catch { refreshNeeded = true }
        }
        if !removed.isEmpty { AppServices.shared.library.scan(force: true) }
        var message = "Deleted \(countLabel(removed.count, "song")) from device."
        if !result.failed.isEmpty { message += " \(result.failed.count) files could not be deleted and remain selected." }
        if refreshNeeded { message += " Refreshing the library." }
        show(message)
        return Set(removed.map(\.id))
    }

    func fixTags(_ songs: [Song]) {
        let started = AppServices.shared.fixTags.fixInPlace(songs)
        show(started ? "Fixing tags for these songs. You can keep browsing." : "A tag repair is already running, or no songs are available.")
    }

    func dismissMessage(id: UUID) {
        if messageID == id { message = nil }
    }

    /// [slots]: each song's playlist position, when [origin] is a playlist (a song may be in it twice).
    func play(_ songs: [Song], startIndex: Int, origin: CollectionRef? = nil, slots: [Int]? = nil, source: PlaybackSource? = nil) {
        if songs.isEmpty { return }
        player.playCollection(songs, startIndex: min(max(startIndex, 0), songs.count - 1), origin: origin, slots: slots, source: source)
    }

    func playInOrder(_ songs: [Song], origin: CollectionRef? = nil, slots: [Int]? = nil, source: PlaybackSource? = nil) {
        if songs.isEmpty { return }
        player.setShuffleModeEnabled(false)
        player.playCollection(songs, startIndex: 0, origin: origin, slots: slots, source: source)
    }

    /// Plays [songs] shuffled: the same shuffle mode the playlists use.
    func playShuffled(_ songs: [Song], origin: CollectionRef? = nil, slots: [Int]? = nil, source: PlaybackSource? = nil) {
        if songs.isEmpty { return }
        player.setShuffleModeEnabled(true)
        player.playCollection(songs, startIndex: Int.random(in: 0..<songs.count), origin: origin, slots: slots, source: source)
    }

    func playNext(_ song: Song, source: PlaybackSource? = nil) {
        player.playNext(song, source: source)
        show("\"\(song.title)\" will play next")
    }

    func addToQueue(_ song: Song, source: PlaybackSource? = nil) {
        player.addToQueue(song, source: source)
        show("Added to queue")
    }

    func toggleFavorite(_ song: Song) {
        do {
            try database.toggleFavorite(songId: song.id)
        } catch { show("Couldn't change the favourite: \(error.localizedDescription)") }
    }

    func setRating(_ song: Song, rating: Int) {
        let clamped = max(0, min(5, rating))
        do {
            try database.setRating(songId: song.id, clamped)
        } catch {
            show("Couldn't save rating: \(error.localizedDescription)")
            return
        }
        let url = song.url
        Task.detached(priority: .utility) {
            var request = TagWriteRequest()
            if clamped > 0 { request.rating = clamped }
            else { request.clearRating = true }
            try? TagWriter.write(request, to: url)
        }
        show(clamped > 0 ? String(repeating: "★", count: clamped) : L("Rating cleared"))
    }

    /// The library songs with [ids], in that order (missing ones left out).
    func songs(_ ids: [Int64]) -> [Song] {
        let found = (try? database.songs(ids: ids)) ?? []
        let byId = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byId[$0] }
    }

    // MARK: Smart Radio

    /// Starts a new queue: the seed's start song, then the radio's picks, in radio order.
    func startRadio(_ seed: RadioSeed) {
        Task {
            guard let plan = await mixes.radio(seed) else { return report(nil) }
            playRadio(plan)
        }
    }

    /// Browsing is silent. Play, Shuffle and track selection retain the same station session.
    func playRadio(_ plan: RadioPlan, startingAt songId: Int64? = nil, shuffled: Bool = false) {
        let queue = songs([plan.startSongId] + plan.songIds)
        guard !queue.isEmpty else { return report(nil) }
        let index = songId.flatMap { id in queue.firstIndex { $0.id == id } } ?? (shuffled ? Int.random(in: 0..<queue.count) : 0)
        player.setShuffleModeEnabled(shuffled)
        player.playCollection(queue, startIndex: index, origin: nil)
        radio = RadioSession(seed: plan.seed, startSongId: queue[index].id, suggested: Set(queue.map(\.id)))
        // The station page already says what the radio is built from; playing it needs no toast.
    }

    /// A radio from the song playing now: it keeps playing and the radio replaces what comes next.
    func startRadioFromCurrent() {
        guard let current = player.state.currentSong else { return }
        replaceUpcomingWithRadio(.song(current.id), startSongId: current.id, exclude: [])
    }

    /// Fresh picks for the radio in the queue, avoiding the songs it already suggested.
    func refreshRadio() {
        guard let session = radio else { return }
        replaceUpcomingWithRadio(session.seed, startSongId: session.startSongId, exclude: session.suggested)
    }

    private func replaceUpcomingWithRadio(_ seed: RadioSeed, startSongId: Int64, exclude: Set<Int64>) {
        Task {
            guard let plan = await mixes.radio(seed, exclude: exclude, startSongId: startSongId) else { return report(nil) }
            let picks = songs(plan.songIds)
            if picks.isEmpty { return report(plan) }
            player.setShuffleModeEnabled(false)
            player.replaceUpcoming(picks)
            radio = RadioSession(seed: seed, startSongId: startSongId, suggested: exclude.union(plan.songIds))
            report(plan)
        }
    }

    private func report(_ plan: RadioPlan?) {
        guard let plan else { return show("No songs to start a radio from") }
        if plan.songIds.isEmpty { return show("Not enough other songs for a radio from “\(plan.name)”") }
        let basis = plan.basedOn.map(\.label)
        let reasons: String
        switch basis.count {
        case 0: reasons = ""
        case 1: reasons = " · by \(basis[0])"
        default: reasons = " · by \(basis.dropLast().joined(separator: ", ")) and \(basis.last!)"
        }
        show("Radio from “\(plan.name)”: \(plan.songIds.count) songs\(reasons)")
    }

    // MARK: Playlists

    func createPlaylist(_ name: String, songs: [Song] = []) {
        let trimmed = name.trimmed
        if trimmed.isEmpty { return }
        do {
            _ = try database.createPlaylist(name: trimmed, songIds: songs.map(\.id))
            show(songs.isEmpty ? "Created \"\(trimmed)\"" : "Added to \"\(trimmed)\"")
        } catch {
            show("Couldn't create the playlist: \(error.localizedDescription)")
        }
    }

    func add(_ songs: [Song], to playlist: Playlist) {
        do {
            var added = 0
            for song in songs where try database.appendSong(song.id, toPlaylist: playlist.id) { added += 1 }
            show(added == 0 ? "Already in \"\(playlist.name)\"" : "Added \(countLabel(added, "song")) to \"\(playlist.name)\"")
        } catch {
            show("Couldn't add to the playlist: \(error.localizedDescription)")
        }
    }
}
