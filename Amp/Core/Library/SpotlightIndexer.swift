import CoreSpotlight
import Foundation
import UIKit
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

        var priorityOrder: Int {
            switch self {
            case .song: 0
            case .album: 1
            case .artist: 2
            }
        }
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
/// using a serial two-pass pipeline:
///  1. Immediately index all missing/changed items with cached thumbnails so 100% of songs appear right away.
///  2. Enrich any remaining uncached thumbnails in small background batches without starving Pass 1.
@MainActor
final class SpotlightIndexer {
    private struct Snapshot {
        let songs: [Song]
        let albums: [Album]
        let artists: [Artist]
        let albumCoverSong: [Int64: Song]
    }

    private static let manifestVersion = "v2"
    private static let metaPrefix = "\(manifestVersion)|meta|"
    private static let fullPrefix = "\(manifestVersion)|full|"

    private var coalesceTask: Task<Void, Never>?
    private var isWorkerRunning = false
    private var lastSnapshot: Snapshot?
    private var pendingSnapshot: Snapshot?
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
                self.scheduleSync(songs: snap.songs, albums: snap.albums, artists: snap.artists, albumCoverSong: snap.albumCoverSong, delayMs: 1500)
            }
        }
    }

    deinit {
        if let artworkObserver {
            NotificationCenter.default.removeObserver(artworkObserver)
        }
    }

    func scheduleSync(songs: [Song], albums: [Album], artists: [Artist], albumCoverSong: [Int64: Song], delayMs: Int = 250) {
        let snapshot = Snapshot(songs: songs, albums: albums, artists: artists, albumCoverSong: albumCoverSong)
        lastSnapshot = snapshot
        pendingSnapshot = snapshot
        guard Self.isEnabled else { return }
        guard !isWorkerRunning else { return }

        coalesceTask?.cancel()
        coalesceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            await self.drainPendingSnapshots()
        }
    }

    private func drainPendingSnapshots() async {
        guard !isWorkerRunning else { return }
        isWorkerRunning = true
        defer { isWorkerRunning = false }

        while let snapshot = pendingSnapshot {
            pendingSnapshot = nil
            let albumLabel = L("Album")
            let artistLabel = L("Artist")
            let bgTask = UIApplication.shared.beginBackgroundTask(withName: "AmpSpotlightIndex")
            await Task.detached(priority: .utility) {
                let specs = Self.buildSpecs(
                    songs: snapshot.songs,
                    albums: snapshot.albums,
                    artists: snapshot.artists,
                    albumCoverSong: snapshot.albumCoverSong,
                    albumLabel: albumLabel,
                    artistLabel: artistLabel
                )
                await Self.applySpecs(specs)
            }.value
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
            }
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

    private nonisolated static func applySpecs(_ specs: [SpotlightEntrySpec]) async {
        let specsByID = Dictionary(specs.map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
        var manifest = loadManifest()

        let baseSignatures = specsByID.mapValues(\.signature)
        let previousBase = manifest.mapValues { stripStagePrefix($0) }
        let baseDiff = SpotlightIndexDiff.compute(previous: previousBase, desired: baseSignatures)

        let index = CSSearchableIndex.default()

        // 1. Delete removed items cleanly.
        let deleteBatchSize = 200
        for start in stride(from: 0, to: baseDiff.removedIdentifiers.count, by: deleteBatchSize) {
            let end = min(start + deleteBatchSize, baseDiff.removedIdentifiers.count)
            let batch = Array(baseDiff.removedIdentifiers[start..<end])
            do {
                try await deleteItems(batch, on: index)
                for id in batch { manifest.removeValue(forKey: id) }
            } catch {
                continue
            }
        }
        if !baseDiff.removedIdentifiers.isEmpty {
            saveManifest(manifest)
        }

        // Order all updates so Songs are indexed first, then Albums, then Artists.
        let prioritizedChanged = baseDiff.changedIdentifiers.sorted { lhs, rhs in
            let lo = specsByID[lhs]?.kind.priorityOrder ?? 3
            let ro = specsByID[rhs]?.kind.priorityOrder ?? 3
            if lo != ro { return lo < ro }
            return lhs < rhs
        }

        // 2. Pass 1 (Fast): Index all missing/changed items immediately using only cached artwork.
        let pass1BatchSize = 120
        for start in stride(from: 0, to: prioritizedChanged.count, by: pass1BatchSize) {
            let end = min(start + pass1BatchSize, prioritizedChanged.count)
            let batchIDs = Array(prioritizedChanged[start..<end])
            let built: [(id: String, item: CSSearchableItem, hasThumb: Bool)] = autoreleasepool {
                batchIDs.compactMap { id in
                    guard let spec = specsByID[id] else { return nil }
                    let (item, hasThumb) = makeSearchableItem(from: spec, allowDiskAudioRead: false)
                    return (id, item, hasThumb)
                }
            }
            let succeededIDs = await indexResiliently(built.map { ($0.id, $0.item) }, on: index)
            if !succeededIDs.isEmpty {
                let thumbMap = Dictionary(built.map { ($0.id, $0.hasThumb) }, uniquingKeysWith: { first, _ in first })
                for id in succeededIDs {
                    guard let sig = baseSignatures[id] else { continue }
                    let prefix = (thumbMap[id] == true) ? fullPrefix : metaPrefix
                    manifest[id] = prefix + sig
                }
                saveManifest(manifest)
            }
        }

        // 3. Pass 2 (Background Enrichment): Extract remaining uncached thumbnails and attach to Spotlight.
        let needsArtworkIDs = specs.compactMap { spec -> String? in
            guard let sig = baseSignatures[spec.identifier],
                  manifest[spec.identifier] == metaPrefix + sig else { return nil }
            return spec.identifier
        }
        let pass2BatchSize = 20
        for start in stride(from: 0, to: needsArtworkIDs.count, by: pass2BatchSize) {
            let end = min(start + pass2BatchSize, needsArtworkIDs.count)
            let batchIDs = Array(needsArtworkIDs[start..<end])
            let built: [(id: String, item: CSSearchableItem, hasThumb: Bool)] = autoreleasepool {
                batchIDs.compactMap { id in
                    guard let spec = specsByID[id] else { return nil }
                    let (item, hasThumb) = makeSearchableItem(from: spec, allowDiskAudioRead: true)
                    return (id, item, hasThumb)
                }
            }
            let withArt = built.filter(\.hasThumb)
            var failedIDs = Set<String>()
            if !withArt.isEmpty {
                let succeeded = Set(await indexResiliently(withArt.map { ($0.id, $0.item) }, on: index))
                for entry in withArt where !succeeded.contains(entry.id) {
                    failedIDs.insert(entry.id)
                }
            }
            for entry in built where !failedIDs.contains(entry.id) {
                if let sig = baseSignatures[entry.id] {
                    manifest[entry.id] = fullPrefix + sig
                }
            }
            saveManifest(manifest)
        }
    }

    private nonisolated static func stripStagePrefix(_ stored: String) -> String {
        if stored.hasPrefix(fullPrefix) {
            return String(stored.dropFirst(fullPrefix.count))
        }
        if stored.hasPrefix(metaPrefix) {
            return String(stored.dropFirst(metaPrefix.count))
        }
        return stored
    }

    private nonisolated static func indexResiliently(_ entries: [(id: String, item: CSSearchableItem)], on index: CSSearchableIndex) async -> [String] {
        guard !entries.isEmpty else { return [] }
        do {
            try await indexItems(entries.map(\.item), on: index)
            return entries.map(\.id)
        } catch {
            // Fall back per-item so one problematic item never stalls the rest of the catalog.
            var succeeded: [String] = []
            for entry in entries {
                if (try? await indexItems([entry.item], on: index)) != nil {
                    succeeded.append(entry.id)
                }
            }
            return succeeded
        }
    }

    private nonisolated static func makeSearchableItem(from spec: SpotlightEntrySpec, allowDiskAudioRead: Bool) -> (CSSearchableItem, Bool) {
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

        var thumbData: Data?
        if let path = spec.imageFilePath {
            thumbData = ArtworkLoader.shared.spotlightThumbnailData(atPath: path, maxPixels: 120, allowDiskFileRead: allowDiskAudioRead)
        } else if let url = spec.audioArtworkURL {
            thumbData = ArtworkLoader.shared.spotlightThumbnailData(for: url, maxPixels: 120, allowAudioRead: allowDiskAudioRead)
        }
        attributes.thumbnailData = thumbData

        let item = CSSearchableItem(
            uniqueIdentifier: spec.identifier,
            domainIdentifier: spec.kind.rawValue,
            attributeSet: attributes
        )
        item.expirationDate = .distantFuture
        return (item, thumbData != nil)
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
