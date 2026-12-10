import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Deep-link target embedded in CoreSpotlight item identifiers.
enum SpotlightTarget: Equatable, Sendable {
    case song(Int64)
    case album(Int64)
    case artist(Int64)

    init?(identifier: String) {
        let parts = identifier.split(separator: ".", maxSplits: 2)
        guard parts.count == 3, parts[0] == "amp", let id = Int64(parts[2]) else { return nil }
        switch parts[1] {
        case "song": self = .song(id)
        case "album": self = .album(id)
        case "artist": self = .artist(id)
        default: return nil
        }
    }

    var identifier: String {
        switch self {
        case .song(let id): "amp.song.\(id)"
        case .album(let id): "amp.album.\(id)"
        case .artist(let id): "amp.artist.\(id)"
        }
    }
}

/// Incoming Spotlight tap or external audio file open request.
enum SpotlightLaunchAction: Equatable, Sendable {
    case target(SpotlightTarget)
    case openFile(URL)
}

/// Holds a pending Spotlight/file launch request until player queue restoration finishes.
struct SpotlightLaunchGate {
    private var pending: SpotlightLaunchAction?

    mutating func request(_ action: SpotlightLaunchAction) {
        pending = action
    }

    mutating func take(restored: Bool) -> SpotlightLaunchAction? {
        guard restored else { return nil }
        defer { pending = nil }
        return pending
    }
}

/// Computes minimal CoreSpotlight updates between the previous manifest and current catalog.
struct SpotlightIndexDiff: Equatable, Sendable {
    let removedIdentifiers: [String]
    let changedIdentifiers: [String]

    static func compute(previous: [String: String], desired: [String: String]) -> SpotlightIndexDiff {
        let removed = previous.keys.filter { desired[$0] == nil }.sorted()
        let changed = desired.compactMap { key, signature in
            previous[key] == signature ? nil : key
        }.sorted()
        return SpotlightIndexDiff(removedIdentifiers: removed, changedIdentifiers: changed)
    }
}

/// Lightweight snapshot of one searchable item before loading artwork bytes.
struct SpotlightEntrySpec: Equatable, Sendable {
    enum Kind: String, Sendable {
        case song = "amp.songs"
        case album = "amp.albums"
        case artist = "amp.artists"
    }

    let identifier: String
    let kind: Kind
    let signature: String
    let title: String
    let subtitle: String?
    let artist: String?
    let album: String?
    let genre: String?
    let durationSeconds: Double?
    let trackNumber: Int?
    let keywords: [String]
    let audioArtworkURL: URL?
    let imageFilePath: String?

    static func song(_ song: Song, artworkRevision: Int) -> SpotlightEntrySpec {
        let stem = song.url.deletingPathExtension().lastPathComponent
        let subtitle = song.album == unknownAlbum ? song.artist : "\(song.artist) · \(song.album)"
        let signature = [
            "s",
            song.title,
            song.artist,
            song.album,
            song.genre ?? "",
            String(song.trackNumber),
            String(song.durationMs),
            String(song.dateModified),
            song.path,
            String(artworkRevision),
        ].joined(separator: "\u{1F}")
        return SpotlightEntrySpec(
            identifier: SpotlightTarget.song(song.id).identifier,
            kind: .song,
            signature: signature,
            title: song.title,
            subtitle: subtitle,
            artist: song.artist,
            album: song.album == unknownAlbum ? nil : song.album,
            genre: song.genre,
            durationSeconds: song.durationMs > 0 ? Double(song.durationMs) / 1000.0 : nil,
            trackNumber: song.trackNumber > 0 ? song.trackNumber : nil,
            keywords: uniqueKeywords([song.title, song.artist, song.album == unknownAlbum ? nil : song.album, song.genre, stem]),
            audioArtworkURL: song.url,
            imageFilePath: nil
        )
    }

    static func album(_ album: Album, coverURL: URL?, coverDateModified: Int64, coverRevision: Int, albumLabel: String) -> SpotlightEntrySpec {
        let subtitle = album.artist.isEmpty ? albumLabel : "\(albumLabel) · \(album.artist)"
        let signature = [
            "al",
            album.title,
            album.artist,
            String(album.songCount),
            coverURL?.path ?? "",
            String(coverDateModified),
            String(coverRevision),
            albumLabel,
        ].joined(separator: "\u{1F}")
        return SpotlightEntrySpec(
            identifier: SpotlightTarget.album(album.id).identifier,
            kind: .album,
            signature: signature,
            title: album.title,
            subtitle: subtitle,
            artist: album.artist,
            album: album.title,
            genre: nil,
            durationSeconds: nil,
            trackNumber: nil,
            keywords: uniqueKeywords([album.title, album.artist]),
            audioArtworkURL: coverURL,
            imageFilePath: nil
        )
    }

    static func artist(_ artist: Artist, fallbackAudioURL: URL?, artworkRevision: Int, artistLabel: String) -> SpotlightEntrySpec {
        let resolvedImage = artist.artworkPath.map(LibraryPaths.resolveImage)
        let signature = [
            "ar",
            artist.name,
            String(artist.songCount),
            resolvedImage ?? "",
            fallbackAudioURL?.path ?? "",
            String(artworkRevision),
            artistLabel,
        ].joined(separator: "\u{1F}")
        return SpotlightEntrySpec(
            identifier: SpotlightTarget.artist(artist.id).identifier,
            kind: .artist,
            signature: signature,
            title: artist.name,
            subtitle: artistLabel,
            artist: artist.name,
            album: nil,
            genre: nil,
            durationSeconds: nil,
            trackNumber: nil,
            keywords: uniqueKeywords([artist.name]),
            audioArtworkURL: resolvedImage == nil ? fallbackAudioURL : nil,
            imageFilePath: resolvedImage
        )
    }

    static func uniqueKeywords(_ values: [String?]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in values {
            guard let trimmed = raw?.trimmed, !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

/// Synchronizes Amp's music catalog (songs, albums, artists) with iOS CoreSpotlight
/// using incremental diffs and compact artwork thumbnails so Spotlight launches playback directly.
@MainActor
final class SpotlightIndexer {
    private var syncTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lastSnapshot: (songs: [Song], albums: [Album], artists: [Artist], albumCoverSong: [Int64: Song])?
    private var artworkObserver: NSObjectProtocol?

    private nonisolated static var manifestURL: URL {
        LibraryPaths.supportFolder.appendingPathComponent("spotlight-manifest.json")
    }

    private static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            && CSSearchableIndex.isIndexingAvailable()
    }

    init() {
        artworkObserver = NotificationCenter.default.addObserver(forName: ArtworkLoader.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let snap = self.lastSnapshot else { return }
                self.scheduleSync(songs: snap.songs, albums: snap.albums, artists: snap.artists, albumCoverSong: snap.albumCoverSong)
            }
        }
    }

    deinit {
        if let artworkObserver {
            NotificationCenter.default.removeObserver(artworkObserver)
        }
    }

    func scheduleSync(songs: [Song], albums: [Album], artists: [Artist], albumCoverSong: [Int64: Song]) {
        lastSnapshot = (songs, albums, artists, albumCoverSong)
        guard Self.isEnabled else { return }

        generation &+= 1
        let currentGen = generation
        let albumLabel = L("Album")
        let artistLabel = L("Artist")
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self, self.generation == currentGen else { return }
            let specs = Self.buildSpecs(
                songs: songs,
                albums: albums,
                artists: artists,
                albumCoverSong: albumCoverSong,
                albumLabel: albumLabel,
                artistLabel: artistLabel
            )
            await Task.detached(priority: .utility) {
                await Self.applySpecs(specs, isCancelled: { Task.isCancelled })
            }.value
        }
    }

    private nonisolated static func buildSpecs(
        songs: [Song],
        albums: [Album],
        artists: [Artist],
        albumCoverSong: [Int64: Song],
        albumLabel: String,
        artistLabel: String
    ) -> [SpotlightEntrySpec] {
        var specs: [SpotlightEntrySpec] = []
        specs.reserveCapacity(songs.count + albums.count + artists.count)

        var firstSongByArtist: [Int64: Song] = [:]
        firstSongByArtist.reserveCapacity(artists.count)
        for song in songs {
            if firstSongByArtist[song.artistId] == nil {
                firstSongByArtist[song.artistId] = song
            }
            let rev = ArtworkLoader.shared.revision(for: song.url.path)
            specs.append(.song(song, artworkRevision: rev))
        }

        for album in albums where album.songCount > 0 && album.title != unknownAlbum {
            let cover = albumCoverSong[album.id]
            let coverRev = cover.map { ArtworkLoader.shared.revision(for: $0.url.path) } ?? 0
            specs.append(.album(album, coverURL: cover?.url, coverDateModified: cover?.dateModified ?? 0, coverRevision: coverRev, albumLabel: albumLabel))
        }

        for artist in artists where artist.songCount > 0 && artist.name != unknownArtist {
            let fallback = firstSongByArtist[artist.id]
            let rev: Int
            if let path = artist.artworkPath.map(LibraryPaths.resolveImage) {
                rev = ArtworkLoader.shared.revision(for: path)
            } else if let fallback {
                rev = ArtworkLoader.shared.revision(for: fallback.url.path)
            } else {
                rev = 0
            }
            specs.append(.artist(artist, fallbackAudioURL: fallback?.url, artworkRevision: rev, artistLabel: artistLabel))
        }

        return specs
    }

    private nonisolated static func applySpecs(_ specs: [SpotlightEntrySpec], isCancelled: @Sendable () -> Bool) async {
        let specsByID = Dictionary(specs.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        let desired = specsByID.mapValues(\.signature)
        var manifest = loadManifest()
        let diff = SpotlightIndexDiff.compute(previous: manifest, desired: desired)
        guard !diff.removedIdentifiers.isEmpty || !diff.changedIdentifiers.isEmpty else { return }

        let index = CSSearchableIndex.default()

        // 1. Delete removed items in chunks.
        let deleteBatchSize = 200
        for start in stride(from: 0, to: diff.removedIdentifiers.count, by: deleteBatchSize) {
            if isCancelled() { return }
            let end = min(start + deleteBatchSize, diff.removedIdentifiers.count)
            let batch = Array(diff.removedIdentifiers[start..<end])
            do {
                try await deleteItems(batch, on: index)
                for id in batch { manifest.removeValue(forKey: id) }
            } catch {
                return
            }
        }
        if !diff.removedIdentifiers.isEmpty {
            saveManifest(manifest)
        }

        // 2. Index new/changed items in small batches so thumbnails don't spike memory.
        let indexBatchSize = 40
        for start in stride(from: 0, to: diff.changedIdentifiers.count, by: indexBatchSize) {
            if isCancelled() { return }
            let end = min(start + indexBatchSize, diff.changedIdentifiers.count)
            let batchIDs = diff.changedIdentifiers[start..<end]
            let items: [CSSearchableItem] = autoreleasepool {
                batchIDs.compactMap { id in
                    guard let spec = specsByID[id] else { return nil }
                    return makeSearchableItem(from: spec)
                }
            }
            guard !items.isEmpty else { continue }
            do {
                try await indexItems(items, on: index)
                for id in batchIDs {
                    if let sig = desired[id] { manifest[id] = sig }
                }
                saveManifest(manifest)
            } catch {
                return
            }
        }
    }

    private nonisolated static func makeSearchableItem(from spec: SpotlightEntrySpec) -> CSSearchableItem {
        let contentType: UTType = spec.kind == .artist ? .content : .audio
        let attributes = CSSearchableItemAttributeSet(contentType: contentType)
        attributes.title = spec.title
        attributes.displayName = spec.title
        attributes.contentDescription = spec.subtitle
        attributes.artist = spec.artist
        attributes.album = spec.album
        attributes.musicalGenre = spec.genre
        attributes.duration = spec.durationSeconds.map { NSNumber(value: $0) }
        attributes.audioTrackNumber = spec.trackNumber.map { NSNumber(value: $0) }
        attributes.keywords = spec.keywords

        if let path = spec.imageFilePath {
            attributes.thumbnailData = ArtworkLoader.shared.spotlightThumbnailData(atPath: path, maxPixels: 180)
        } else if let url = spec.audioArtworkURL {
            attributes.thumbnailData = ArtworkLoader.shared.spotlightThumbnailData(for: url, maxPixels: 180)
        }

        let item = CSSearchableItem(
            uniqueIdentifier: spec.identifier,
            domainIdentifier: spec.kind.rawValue,
            attributeSet: attributes
        )
        item.expirationDate = .distantFuture
        return item
    }

    private nonisolated static func indexItems(_ items: [CSSearchableItem], on index: CSSearchableIndex) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            index.indexSearchableItems(items) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private nonisolated static func deleteItems(_ identifiers: [String], on index: CSSearchableIndex) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            index.deleteSearchableItems(withIdentifiers: identifiers) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    private nonisolated static func loadManifest() -> [String: String] {
        guard let data = try? Data(contentsOf: manifestURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private nonisolated static func saveManifest(_ manifest: [String: String]) {
        guard let data = try? JSONEncoder().encode(manifest) else { return }
        try? data.write(to: manifestURL, options: [.atomic])
    }
}
