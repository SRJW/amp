import Foundation
import Observation

/// Where the shown lyrics come from.
enum LyricsOrigin: Equatable {
    /// The file's own tags.
    case file
    /// Fetched online earlier and kept in the app.
    case onlineSaved
    /// Fetched online just now.
    case online
}

/// The online lookup for the playing song, as the lyrics page shows it.
enum LyricsLookup: Equatable {
    case idle, searching, notFound, instrumental, offline
    case rateLimited
    case failed(String)
    case switching(String)
    case usingFallback(String)

    var isSearching: Bool {
        if case .searching = self { return true }
        if case .switching = self { return true }
        return false
    }
}

/// A manual online search started from the lyrics page.
enum ManualLyricsSearch: Equatable {
    case idle, searching
    case results([LyricsCandidate])
    case resultsWithNotice([LyricsCandidate], String)
    case error(String)
}

/// What the lyrics page shows for one song.
struct SongLyrics: Equatable {
    let songId: Int64
    let text: String?
    var origin: LyricsOrigin = .file
    var provider: String?
    var sourceID = "file"
    var timing: LyricsTiming?
    var lookup: LyricsLookup = .idle
    /// The file has readable lyrics of its own.
    var hasFileLyrics = false
    var search: ManualLyricsSearch = .idle

    var parsed: Lyrics? { LyricsParser.parse(text) }
    var syncedServiceNotice: String? {
        let reason: String
        switch lookup {
        case .failed(let message), .switching(let message), .usingFallback(let message): reason = message
        case .offline: reason = "Lyrics services couldn’t be reached"
        case .rateLimited: reason = "LRCLIB is rate-limited"
        default: return nil
        }
        if text != nil {
            let source = provider ?? (origin == .file ? "file lyrics" : "saved lyrics")
            let kind = (timing ?? .none) >= .line ? "synced" : "not synced"
            let saved = origin == .onlineSaved ? "saved " : ""
            return "\(reason). Using \(saved)\(source) · \(kind)."
        }
        if lookup.isSearching { return "\(reason). Switching lyrics source…" }
        return reason + ". No alternate lyrics could be loaded."
    }

}

/// The playing song's lyrics: real embedded/saved synchronization can paint immediately;
/// provider failures immediately switch to available alternatives with an explicit reason.
/// Plain fallback is labelled unsynced. Lookups start when the lyrics are shown,
/// send only title, artist, album and duration, and are kept so they work offline.
@MainActor
@Observable
final class LyricsStore {
    private(set) var current: SongLyrics?
    let timingPreferences = LyricsTimingPreferences()
    private(set) var savedLyrics: CachedLyrics?
    private(set) var downloadError: String?
    private(set) var embedNotice: String?
    private(set) var savingLyrics = false
    private(set) var embeddingLyrics = false
    private var preferredFileSongs: Set<Int64> = []
    private var fromSidecarLRC = false
    var currentIsDownloaded: Bool {
        savedLyrics?.explicitDownload == true && savedLyrics?.candidate == online?.candidate
    }
    var canDownload: Bool { current?.origin != .file && online?.candidate?.bestText != nil && !currentIsDownloaded }
    var canEmbed: Bool {
        guard let song, let current, let text = current.text, !text.isBlank else { return false }
        let offset = timingPreferences.offset(for: LyricsTimingContext(song: song, lyrics: current))
        return current.origin != .file || fromSidecarLRC || offset != 0
    }

    private let database: LibraryDatabase
    private let repository: OnlineLyricsRepository
    @ObservationIgnored private var song: Song?
    @ObservationIgnored private var embedded: String?
    @ObservationIgnored private var online: OnlineView?
    @ObservationIgnored private var manual: ManualLyricsSearch = .idle
    @ObservationIgnored private var lookupTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var lookupID = UUID()

    /// The online lookup state of one song.
    private struct OnlineView {
        let songId: Int64
        var lookup: LyricsLookup
        var candidate: LyricsCandidate?
        var fromCache = false
        var userChosen = false
    }

    init(database: LibraryDatabase, repository: OnlineLyricsRepository) {
        self.database = database
        self.repository = repository
    }

    /// Reads embedded DB lyrics, falling back to an adjacent `<track>.lrc` sidecar file if it offers synced lines.
    private func readLocalLyrics(for song: Song) -> (text: String?, isSidecar: Bool) {
        let dbLyrics = try? database.lyrics(songId: song.id)
        let dbTiming = Self.timing(dbLyrics)
        if dbTiming >= .line { return (dbLyrics, false) }
        let sidecarURL = song.url.deletingPathExtension().appendingPathExtension("lrc")
        if let raw = try? String(contentsOf: sidecarURL, encoding: .utf8).nonBlank,
           Self.timing(raw) > dbTiming {
            return (raw, true)
        }
        return (dbLyrics, false)
    }

    /// The lyrics page shows [song]: read its file lyrics and look online if needed (once per song).
    func shown(_ song: Song) {
        let metadataChanged = self.song?.lyricsTrack != song.lyricsTrack
        if metadataChanged || embedded == nil {
            if metadataChanged { online = nil }
            cancelSearch()
            self.song = song
            let local = readLocalLyrics(for: song)
            embedded = local.text
            fromSidecarLRC = local.isSidecar
            manual = .idle
            savedLyrics = nil; downloadError = nil; embedNotice = nil
            Task {
                let saved = await repository.saved(song.lyricsTrack)
                guard self.song?.lyricsTrack == song.lyricsTrack else { return }
                savedLyrics = saved
            }
        }
        if preferredFileSongs.contains(song.id) { online = OnlineView(songId: song.id, lookup: .idle); publish(); return }
        if online?.songId != song.id || (online?.lookup.isSearching == true && lookupTask == nil) {
            startLookup(refresh: false)
        }
        publish()
    }

    func refresh() {
        if let song { preferredFileSongs.remove(song.id) }
        startLookup(refresh: true)
    }

    func downloadLyrics() {
        guard !savingLyrics, let song, let candidate = online?.candidate, canDownload else { return }
        savingLyrics = true; downloadError = nil
        Task {
            defer { savingLyrics = false }
            do {
                try await repository.download(song.lyricsTrack, candidate: candidate)
                let saved = await repository.saved(song.lyricsTrack)
                if self.song?.lyricsTrack == song.lyricsTrack { savedLyrics = saved }
            } catch { if self.song?.lyricsTrack == song.lyricsTrack { downloadError = "Lyrics could not be saved. Check available storage and retry." } }
        }
    }

    /// Writes the active lyrics as clean line-by-line LRC directly into the audio file's tags
    /// (MP3 USLT, MP4/M4A/ALAC ©lyr, FLAC/Ogg LYRICS) and updates the local database.
    func embedLyrics() {
        guard !embeddingLyrics, let song, let current, let rawText = current.text?.nonBlank else { return }
        let context = LyricsTimingContext(song: song, lyrics: current)
        let offset = timingPreferences.offset(for: context)
        let formatted = LyricsFormatter.lineByLineLRC(from: rawText, offsetMs: offset)
        let targetURL = song.url
        let songId = song.id
        let track = song.lyricsTrack
        embeddingLyrics = true
        downloadError = nil
        embedNotice = nil
        Task {
            defer { embeddingLyrics = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try TagWriter.write(TagWriteRequest(lyrics: formatted), to: targetURL)
                }.value
                try? database.updateLyrics(songId: songId, lyrics: formatted)
                if offset != 0 { try? timingPreferences.save(0, for: context) }
                guard self.song?.lyricsTrack == track else { return }
                embedded = formatted
                fromSidecarLRC = false
                preferredFileSongs.insert(songId)
                online = OnlineView(songId: songId, lookup: .idle)
                embedNotice = L("Lyrics embedded in file")
                publish()
            } catch {
                guard self.song?.lyricsTrack == track else { return }
                downloadError = error.localizedDescription
            }
        }
    }

    func removeDownloadedLyrics() {
        guard !savingLyrics, let song else { return }
        savingLyrics = true; downloadError = nil
        Task {
            defer { savingLyrics = false }
            do {
                try await repository.removeDownload(song.lyricsTrack)
                if self.song?.lyricsTrack == song.lyricsTrack { savedLyrics = nil }
            } catch { if self.song?.lyricsTrack == song.lyricsTrack { downloadError = "Saved lyrics could not be removed. Try again." } }
        }
    }

    func search(_ text: String) {
        guard let song else { return }
        cancelSearch()
        manual = .searching
        publish()
        let repository = repository
        searchTask = Task {
            let response = await repository.search(song.lyricsTrack, freeText: text)
            guard !Task.isCancelled, self.song?.lyricsTrack == song.lyricsTrack else { return }
            searchTask = nil
            switch response {
            case .success(let result):
                if let notice = result.syncedServiceNotice { manual = .resultsWithNotice(result.candidates, notice) }
                else { manual = .results(result.candidates) }
            case .notFound: manual = .results([])
            case .offline: manual = .error("You are offline.")
            case .rateLimited: manual = .error("Lyrics sources are unavailable or rate-limited. No alternate results could be loaded.")
            case .failed(let reason): manual = .error(LyricsFailureMessage.text(reason))
            }
            publish()
        }
    }

    /// The user picked a result: it is shown, kept, and preferred for this song (the file is never changed).
    func choose(_ candidate: LyricsCandidate) {
        guard let song else { return }
        preferredFileSongs.remove(song.id)
        lookupTask?.cancel()
        lookupID = UUID()
        cancelSearch()
        manual = .idle
        let repository = repository
        Task {
            let result = await repository.choose(song.lyricsTrack, candidate)
            guard self.song?.lyricsTrack == song.lyricsTrack else { return }
            online = view(of: result, songId: song.id, previous: nil)
            publish()
        }
    }

    /// Back to the file's own lyrics: the online result for this song is forgotten.
    func useFileLyrics() {
        guard let song else { return }
        preferredFileSongs.insert(song.id)
        lookupTask?.cancel()
        lookupID = UUID()
        cancelSearch()
        savedLyrics = nil
        online = OnlineView(songId: song.id, lookup: .idle)
        publish()
        let track = song.lyricsTrack
        let repository = repository
        Task {
            await repository.forget(track)
            guard self.song?.lyricsTrack == track else { return }
            savedLyrics = await repository.saved(track)
            publish()
        }
    }

    func closeSearch() {
        cancelSearch()
        manual = .idle
        publish()
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
    }

    private func startLookup(refresh: Bool) {
        guard let song else { return }
        lookupTask?.cancel()
        lookupID = UUID()
        cancelSearch()
        manual = .idle
        let requestID = lookupID
        let track = song.lyricsTrack
        let repository = repository
        let previous = online?.songId == song.id ? online : nil
        let previousSync = previous?.candidate.flatMap { $0.timing >= .line ? $0 : nil }
        // Hold unverified plain text while synchronization is checked, including old fallback
        // cache entries. Real embedded synchronization and saved synchronization can paint now.
        online = OnlineView(songId: song.id, lookup: .searching, candidate: previousSync,
                            fromCache: previous?.fromCache == true)
        publish()
        lookupTask = Task {
            let cached = await repository.cached(track)
            guard !Task.isCancelled, self.song?.lyricsTrack == song.lyricsTrack else { return }
            let savedSync = cached?.candidate.flatMap { $0.timing >= .line ? $0 : nil }
            let keep = previousSync ?? savedSync
            if !refresh, Self.timing(embedded) >= .line,
               !(cached?.userChosen == true && savedSync != nil) {
                online = OnlineView(songId: song.id, lookup: .idle)
                publish()
                return
            }
            online = OnlineView(songId: song.id, lookup: .searching, candidate: keep,
                                fromCache: keep != nil && cached?.candidate?.id == keep?.id,
                                userChosen: cached?.userChosen == true)
            publish()
            let recheckEmbeddedPlain = Self.timing(embedded) == .plain && savedSync == nil
            let result = await repository.lookup(track, refresh: refresh || recheckEmbeddedPlain) { [weak self] reason in
                Task { @MainActor [weak self] in
                    guard let self, self.lookupID == requestID, self.song?.lyricsTrack == song.lyricsTrack,
                          self.online?.lookup.isSearching == true else { return }
                    self.online?.lookup = .switching(reason)
                    self.publish()
                }
            }
            guard !Task.isCancelled, self.song?.lyricsTrack == song.lyricsTrack else { return }
            lookupTask = nil
            online = view(of: result, songId: song.id, previous: keep)
            publish()
        }
    }

    private static func timing(_ text: String?) -> LyricsTiming {
        guard let parsed = LyricsParser.parse(text) else { return .none }
        switch parsed {
        case .plain: return .plain
        case .synced: return parsed.hasWordTiming ? .word : .line
        }
    }

    private func view(of result: OnlineLyricsResult, songId: Int64, previous: LyricsCandidate?) -> OnlineView {
        switch result {
        case .found(let candidate, let fromCache, let userChosen, _):
            return OnlineView(songId: songId, lookup: .idle, candidate: candidate, fromCache: fromCache, userChosen: userChosen)
        case .fallback(let fallback):
            return OnlineView(songId: songId, lookup: .usingFallback(fallback.reason), candidate: fallback.candidate,
                              fromCache: fallback.fromCache, userChosen: fallback.userChosen)
        case .notFound: return OnlineView(songId: songId, lookup: .notFound, candidate: previous, fromCache: previous != nil)
        case .instrumental: return OnlineView(songId: songId, lookup: .instrumental)
        case .offline: return OnlineView(songId: songId, lookup: .offline, candidate: previous, fromCache: previous != nil)
        case .rateLimited: return OnlineView(songId: songId, lookup: .rateLimited, candidate: previous, fromCache: previous != nil)
        case .failed(let reason): return OnlineView(songId: songId, lookup: .failed(reason), candidate: previous, fromCache: previous != nil)
        }
    }

    /// The file's own lyrics when it has readable ones (unless the user picked an online result),
    /// otherwise the online result, otherwise the lookup state.
    private func publish() {
        guard let song else {
            current = nil
            return
        }
        let view = online?.songId == song.id ? online : nil
        let fileTiming = Self.timing(embedded)
        let fileUsable = fileTiming != .none
        let permitsPlain: Bool
        switch view?.lookup {
        case .idle?, .notFound?, .failed?, .offline?, .rateLimited?, .switching?, .usingFallback?: permitsPlain = true
        default: permitsPlain = false
        }
        if let view, let candidate = view.candidate, let text = candidate.bestText,
           (candidate.timing >= .line || permitsPlain || view.userChosen),
           (view.userChosen || candidate.timing > fileTiming || !fileUsable) {
            current = SongLyrics(songId: song.id, text: text, origin: view.fromCache ? .onlineSaved : .online, provider: candidate.provider, sourceID: candidate.id,
                                 timing: candidate.timing, lookup: view.lookup, hasFileLyrics: fileUsable, search: manual)
        } else if fileUsable, fileTiming >= .line || permitsPlain {
            current = SongLyrics(songId: song.id, text: embedded, origin: .file, timing: fileTiming,
                                 lookup: view?.lookup ?? .idle, hasFileLyrics: true, search: manual)
        } else {
            current = SongLyrics(songId: song.id, text: nil, origin: .file, lookup: view?.lookup ?? .idle, hasFileLyrics: fileUsable, search: manual)
        }
    }
}
