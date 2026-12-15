import AVFoundation
import CryptoKit
import Foundation

struct ScanProgress: Equatable, Sendable {
    var scanned = 0
    var total = 0
    var currentTitle: String?
    var isComplete = false
}

struct WriteSummary: Equatable, Sendable {
    let upserted: Int
    let removed: Int
    let albums: Int
    var needsFollowUpScan: Bool = false
}

/// One audio file found in the music folder.
struct FoundFile: Equatable {
    let url: URL
    let path: String
    let size: Int64
    let modified: Int64
}

/// A song as the scanner wants to store it, with the raw tags album grouping and credits need.
struct ScannedSong: Equatable {
    var song: Song
    var raw: RawTrack
    var lyrics: String?
}

/// Builds the library from the files in the music folder (Android's MediaStoreScanner + tag
/// enrichment + LibraryWriter). Unchanged files (same path, size and modification time) are not
/// read again; everything else is read from its own tags. One scan is one transaction: a failed
/// scan leaves the previous library intact.
final class LibraryScanner: @unchecked Sendable {
    static let audioExtensions: Set<String> = ["mp3", "m4a", "m4b", "aac", "alac", "mp4", "flac", "wav", "wave", "aif", "aiff", "aifc", "caf", "ogg", "oga", "opus"]

    private let database: LibraryDatabase
    private let folder: URL

    init(database: LibraryDatabase, folder: URL = LibraryPaths.musicFolder) {
        self.database = database
        self.folder = folder
    }

    /// Legacy identity for migration/reference probes. New files receive path-independent IDs.
    static func songId(forPath path: String) -> Int64 {
        IdentityHash.of("file:\(path)")
    }

    func scan(forceRewrite: Bool = false, progress: (ScanProgress) -> Void = { _ in }) throws -> WriteSummary {
        let files = try Self.audioFiles(in: folder)
        progress(ScanProgress(scanned: 0, total: files.count))
        let stored = try storedSongs()
        let byPath = Dictionary(stored.values.map { ($0.song.path, $0) }, uniquingKeysWith: { a, _ in a })
        let savedFingerprints = Dictionary(try database.db.query("SELECT song_id, fingerprint FROM song_file_identity") {
            ($0.int64("song_id"), $0.string("fingerprint"))
        }, uniquingKeysWith: { a, _ in a })
        let paths = Set(files.map(\.path))
        let missing = stored.values.filter { !paths.contains($0.song.path) }
        let missingByFingerprint = Dictionary(grouping: missing.compactMap { item in
            savedFingerprints[item.song.id].map { ($0, item.song.id) }
        }, by: { $0.0 })
        var fingerprints: [String: String] = [:]
        fingerprints.reserveCapacity(files.count)
        for file in files {
            if let existing = byPath[file.path], existing.song.fileSize == file.size,
               existing.song.dateModified == file.modified, let saved = savedFingerprints[existing.song.id], !saved.isEmpty {
                fingerprints[file.path] = saved
            } else {
                fingerprints[file.path] = try Self.fingerprint(file.url, size: file.size)
            }
        }
        let newByFingerprint = Dictionary(grouping: files.filter { byPath[$0.path] == nil }, by: { fingerprints[$0.path]! })
        // Old playlist/stat/bookmark references can predate the fingerprint migration. A new
        // file at that old path must never inherit an orphan's identity merely by path hash.
        let referencedIDs: Set<Int64>
        if files.contains(where: { byPath[$0.path] == nil }) {
            referencedIDs = Set(try database.db.query("""
                SELECT song_id AS id FROM playlist_song_cross_ref
                UNION SELECT song_id AS id FROM listening_stats
                UNION SELECT song_id AS id FROM track_bookmarks
                UNION SELECT song_id AS id FROM waveform_cache
                UNION SELECT song_id AS id FROM library_imports
                UNION SELECT item_id AS id FROM recently_played WHERE kind = 'SONG'
                """) { $0.int64("id") })
        } else { referencedIDs = [] }
        var reservedIDs = Set(stored.keys).union(savedFingerprints.keys).union(referencedIDs)
        var identities: [Int64: String] = [:]
        var scanned: [ScannedSong] = []
        scanned.reserveCapacity(files.count)
        var changedIds = Set<Int64>()
        var seenIds = Set<Int64>()
        seenIds.reserveCapacity(files.count)
        for (index, file) in files.enumerated() {
            let fingerprint = fingerprints[file.path]!
            let id: Int64
            if let existing = byPath[file.path] {
                id = existing.song.id
            } else if let candidates = missingByFingerprint[fingerprint], candidates.count == 1,
                      newByFingerprint[fingerprint]?.count == 1 {
                // Only an unambiguous content match may inherit the old identity.
                id = candidates[0].1
            } else {
                var candidate = IdentityHash.of(UUID().uuidString)
                while candidate == 0 || reservedIDs.contains(candidate) { candidate = IdentityHash.of(UUID().uuidString) }
                id = candidate
            }
            reservedIDs.insert(id)
            identities[id] = fingerprint
            seenIds.insert(id)
            if let existing = stored[id], existing.song.dateModified == file.modified, existing.song.fileSize == file.size,
               existing.song.path == file.path,
               existing.song.codec != nil, existing.song.codec != "AAC/ALAC",
               !(existing.song.isLossless && existing.song.bitDepth == 0),
               !(existing.song.artistId == 0 && ManualArtistAliases.artistNames[CreditText.canonicalKey(existing.song.artist)] != nil) {
                scanned.append(existing)
            } else {
                var fresh = Self.read(file, id: id)
                fresh.song.isFavorite = stored[id]?.song.isFavorite ?? false
                scanned.append(fresh)
                changedIds.insert(id)
            }
            if index % 25 == 0 || index == files.count - 1 {
                progress(ScanProgress(scanned: index + 1, total: files.count, currentTitle: scanned.last?.song.title))
            }
        }
        let fingerprintChanges = identities.filter { savedFingerprints[$0.key] != $0.value }
        let reservedOnly = reservedIDs.subtracting(savedFingerprints.keys).subtracting(identities.keys)
        let previousIds = Set(stored.keys)
        let hasRemovals = !previousIds.isSubset(of: seenIds)
        if !forceRewrite && changedIds.isEmpty && !hasRemovals && fingerprintChanges.isEmpty && reservedOnly.isEmpty {
            progress(ScanProgress(scanned: files.count, total: files.count, isComplete: true))
            return WriteSummary(upserted: 0, removed: 0, albums: 0)
        }
        let latestFiles = try Self.audioFiles(in: folder)
        var needsFollowUpScan = false
        if latestFiles != files {
            let latestByPath = Dictionary(latestFiles.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
            let allScannedIntact = files.allSatisfy { file in
                guard let current = latestByPath[file.path] else { return false }
                return current.size == file.size && current.modified == file.modified
            }
            guard allScannedIntact else { throw ScanError.folderChanged }
            needsFollowUpScan = true
        }
        if !forceRewrite && changedIds.isEmpty && !hasRemovals {
            try database.db.transaction {
                for id in reservedOnly {
                    try database.db.execute("INSERT OR IGNORE INTO song_file_identity (song_id, fingerprint) VALUES (?, '')", [id])
                }
                for (id, fingerprint) in fingerprintChanges {
                    try database.db.execute("INSERT OR REPLACE INTO song_file_identity (song_id, fingerprint) VALUES (?, ?)", [id, fingerprint])
                }
            }
            progress(ScanProgress(scanned: files.count, total: files.count, isComplete: true))
            return WriteSummary(upserted: 0, removed: 0, albums: 0, needsFollowUpScan: needsFollowUpScan)
        }
        let model = LibraryModelBuilder.build(scanned.map(\.raw), aliases: try database.aliases())
        var summary = try write(model: model, scanned: scanned, stored: stored, changedIds: changedIds, identities: fingerprintChanges, reservedOnly: reservedOnly, forceRewrite: forceRewrite)
        summary.needsFollowUpScan = needsFollowUpScan
        for item in scanned where changedIds.contains(item.song.id) {
            ArtworkLoader.shared.forget(path: item.song.url.path)
            if let previous = stored[item.song.id], previous.song.path != item.song.path {
                ArtworkLoader.shared.forget(path: previous.song.url.path)
            }
        }
        progress(ScanProgress(scanned: files.count, total: files.count, isComplete: true))
        return summary
    }

    /// Every playable file under [folder] (subfolders included, hidden files skipped), by path.
    enum ScanError: LocalizedError {
        case inaccessibleFolder, unreadableFile(String), folderChanged
        var errorDescription: String? {
            switch self {
            case .inaccessibleFolder: "The music folder couldn't be read. Your library has been kept unchanged."
            case .unreadableFile(let name): "Couldn't inspect \(name). Your library has been kept unchanged."
            case .folderChanged: "The music folder changed during scanning. Please scan again."
            }
        }
        @MainActor var localizedMessage: String {
            switch self {
            case .inaccessibleFolder: L("The music folder couldn't be read. Your library has been kept unchanged.")
            case .unreadableFile(let name): L("Couldn't inspect %@. Your library has been kept unchanged.", name)
            case .folderChanged: L("The music folder changed during scanning. Please scan again.")
            }
        }

    }

    static func audioFiles(in folder: URL) throws -> [FoundFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw ScanError.inaccessibleFolder }
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, error in
                enumerationError = error
                return false
            }) else { throw ScanError.inaccessibleFolder }
        var found: [FoundFile] = []
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
            guard audioExtensions.contains(url.pathExtension.lowercased()), values.isRegularFile == true else { continue }
            guard let size = values.fileSize, let modified = values.contentModificationDate,
                  let path = LibraryPaths.relativePath(of: url, in: folder) else { throw ScanError.unreadableFile(url.lastPathComponent) }
            found.append(FoundFile(url: url, path: path, size: Int64(size), modified: Int64(modified.timeIntervalSince1970 * 1000)))
        }
        if let enumerationError { throw enumerationError }
        return found.sorted { $0.path < $1.path }
    }

    /// Bounded O(1) content digest: hashes exact byte length plus up to three 64 KB windows
    /// (head, midpoint, tail) so large lossless libraries index in milliseconds without full-disk I/O saturation.
    private static func fingerprint(_ url: URL, size: Int64) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        withUnsafeBytes(of: size.littleEndian) { hash.update(bufferPointer: $0) }
        let window = 64 * 1024
        if size <= Int64(window * 3) {
            if let data = try handle.read(upToCount: window * 3), !data.isEmpty {
                hash.update(data: data)
            }
        } else {
            let offsets: [UInt64] = [
                0,
                UInt64(max(0, size / 2 - Int64(window / 2))),
                UInt64(max(0, size - Int64(window))),
            ]
            for offset in offsets {
                try handle.seek(toOffset: offset)
                if let data = try handle.read(upToCount: window), !data.isEmpty {
                    hash.update(data: data)
                }
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads one file's tags and audio format.
    static func read(_ file: FoundFile, id: Int64) -> ScannedSong {
        let tags = TagReader.read(file.url)
        let format = AudioFormatInfo.read(file.url, fileSize: file.size)
        let fileTitle = file.url.deletingPathExtension().lastPathComponent
        let folder = (file.path as NSString).deletingLastPathComponent
        let rawArtist = tags.artist ?? ""
        let rawAlbum = tags.album ?? ""
        var year = tags.year ?? 0
        if !(1900...2099).contains(year) { year = 0 }
        let song = Song(
            id: id,
            title: tags.title?.nonBlank ?? fileTitle,
            artist: rawArtist.nonBlank ?? unknownArtist,
            album: rawAlbum.nonBlank ?? unknownAlbum,
            durationMs: format.durationMs,
            path: file.path,
            trackNumber: max(tags.trackNumber ?? 0, 0),
            discNumber: max(tags.discNumber ?? 1, 1),
            year: year,
            dateModified: file.modified,
            genre: Genres.join(tags.genres),
            bpm: usableBpm(tags.bpmText),
            composer: tags.composer,
            fileSize: file.size,
            codec: format.codec,
            sampleRate: format.sampleRate,
            bitrate: format.bitrate,
            channels: format.channels,
            bitDepth: format.bitDepth,
            rating: tags.rating ?? 0
        )
        let raw = RawTrack(
            songId: id, title: song.title, rawArtist: rawArtist, rawAlbumArtist: tags.albumArtist?.nonBlank,
            album: rawAlbum, trackNumber: song.trackNumber, discNumber: song.discNumber, folder: folder,
            isCompilation: tags.isCompilation
        )
        return ScannedSong(song: song, raw: raw, lyrics: tags.lyrics?.nonBlank)
    }

    private func storedSongs() throws -> [Int64: ScannedSong] {
        let rows = try database.db.query("SELECT * FROM songs") { r -> ScannedSong in
            let song = LibraryDatabase.song(r)
            let raw = RawTrack(
                songId: song.id, title: song.title, rawArtist: r.string("raw_artist"),
                rawAlbumArtist: r.optionalString("raw_album_artist"), album: r.string("raw_album"),
                trackNumber: song.trackNumber, discNumber: song.discNumber,
                folder: (song.path as NSString).deletingLastPathComponent, isCompilation: r.bool("is_compilation")
            )
            return ScannedSong(song: song, raw: raw, lyrics: r.optionalString("lyrics"))
        }
        return Dictionary(rows.map { ($0.song.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Writes one scan atomically: derived tables are replaced; favorites, playlists, statistics,
    /// bookmarks, artwork and aliases are kept. Unchanged song rows are skipped for fast incremental imports.
    private func write(model: LibraryModel, scanned: [ScannedSong], stored: [Int64: ScannedSong],
                       changedIds: Set<Int64>, identities: [Int64: String], reservedOnly: Set<Int64>, forceRewrite: Bool) throws -> WriteSummary {
        let db = database.db
        let previousIds = Set(stored.keys)
        let scannedIds = Set(scanned.map(\.song.id))
        let removed = Array(previousIds.subtracting(scannedIds))
        let songById = Dictionary(scanned.map { ($0.song.id, $0) }, uniquingKeysWith: { first, _ in first })
        try db.transaction {
            // Re-read mutable user state inside the write lock so favorites or artist photos changed while scanning are never overwritten.
            let liveFavorites = Set(try db.query("SELECT id FROM songs WHERE is_favorite != 0") { $0.int64("id") })
            let liveRatings = Dictionary(
                try db.query("SELECT id, rating FROM songs WHERE rating != 0") { ($0.int64("id"), $0.int("rating")) },
                uniquingKeysWith: { a, _ in a }
            )
            let artwork = try database.artistArtworkByKey()
            for chunk in removed.chunked(into: 500) {
                try db.execute("DELETE FROM library_imports WHERE song_id IN (\(placeholders(chunk.count)))", chunk)
                try db.execute("DELETE FROM songs WHERE id IN (\(placeholders(chunk.count)))", chunk)
            }
            // An empty fingerprint reserves an old ID without retaining file content metadata.
            for id in reservedOnly {
                try db.execute("INSERT OR IGNORE INTO song_file_identity (song_id, fingerprint) VALUES (?, '')", [id])
            }
            for (id, fingerprint) in identities {
                try db.execute("INSERT OR REPLACE INTO song_file_identity (song_id, fingerprint) VALUES (?, ?)", [id, fingerprint])
            }
            let importedAt = LibraryDatabase.now()
            for item in scanned {
                let id = item.song.id
                let assignment = model.songs[id]
                let newArtistId = assignment?.primaryArtistId ?? 0
                let newAlbumId = assignment?.albumId ?? 0
                let isNew = !previousIds.contains(id)
                if isNew {
                    try db.execute("INSERT OR IGNORE INTO library_imports (song_id, added_at) VALUES (?, ?)", [id, importedAt])
                }
                let needsRowWrite: Bool
                if forceRewrite || isNew || changedIds.contains(id) {
                    needsRowWrite = true
                } else if let existing = stored[id]?.song {
                    needsRowWrite = existing.artistId != newArtistId || existing.albumId != newAlbumId
                } else {
                    needsRowWrite = true
                }
                if needsRowWrite {
                    var current = item
                    current.song.isFavorite = liveFavorites.contains(id)
                    if current.song.rating == 0, let liveRating = liveRatings[id] {
                        current.song.rating = liveRating
                    }
                    try insert(current, assignment: assignment, into: db)
                }
            }
            for table in ["song_artist_cross_ref", "albums", "artists", "album_artist_cross_ref", "unverified_credit_segment"] {
                try db.execute("DELETE FROM \(table)")
            }
            for credit in model.credits {
                try db.execute("""
                    INSERT OR REPLACE INTO song_artist_cross_ref (song_id, artist_id, role, position, credit_text, is_unresolved)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """, [credit.songId, credit.artistId, credit.role.rawValue, credit.position, credit.creditText, credit.isUnresolved])
            }
            for album in model.albums {
                // Year and artwork come from the album's first track.
                let first = album.songIds.compactMap { songById[$0]?.song }
                    .min { ($0.discNumber, $0.trackNumber, $0.id) < ($1.discNumber, $1.trackNumber, $1.id) }
                try db.execute("""
                    INSERT OR REPLACE INTO albums (id, title, artist, artist_id, song_count, year, artwork_uri, is_compilation,
                        album_artist_inconsistent, grouping_key)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """, [album.id, album.title, album.displayArtist, album.leadArtistId, album.songIds.count, first?.year ?? 0,
                          first?.path, album.isCompilation, album.albumArtistInconsistent, album.groupingKey])
            }
            for artist in model.artists {
                try db.execute("""
                    INSERT OR REPLACE INTO artists (id, name, song_count, album_count, artwork_uri, artist_key, is_unresolved)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """, [artist.id, artist.name, artist.songCount, artist.albumCount, artwork[artist.key], artist.key, artist.isUnresolved])
            }
            for row in model.albumArtists {
                try db.execute("INSERT OR REPLACE INTO album_artist_cross_ref (album_id, artist_id, position) VALUES (?, ?, ?)",
                               [row.albumId, row.artistId, row.position])
            }
            for row in model.unverifiedSegments {
                try db.execute("""
                    INSERT OR REPLACE INTO unverified_credit_segment (song_id, artist_id, segment_key, segment_index)
                    VALUES (?, ?, ?, ?)
                    """, [row.songId, row.artistId, row.segmentKey, row.segmentIndex])
            }
        }
        return WriteSummary(upserted: scanned.count, removed: removed.count, albums: model.albums.count)
    }

    private func insert(_ item: ScannedSong, assignment: SongAssignment?, into db: SQLiteDatabase) throws {
        let s = item.song
        let artistId: Int64 = assignment?.primaryArtistId ?? 0
        let albumId: Int64 = assignment?.albumId ?? 0
        var args: [SQLBindable] = [s.id, s.title, s.artist, s.album, artistId, albumId, s.durationMs]
        args += [s.path, s.path, s.trackNumber, s.year, s.dateModified, s.path] as [SQLBindable]
        args += [item.lyrics, s.discNumber, s.composer, s.genre, s.isFavorite, s.bpm] as [SQLBindable]
        args += [s.fileSize, s.codec, s.sampleRate, s.bitrate, s.channels, s.bitDepth, s.rating] as [SQLBindable]
        args += [item.raw.rawArtist, item.raw.rawAlbumArtist, item.raw.album, item.raw.isCompilation] as [SQLBindable]
        try db.execute("""
            INSERT OR REPLACE INTO songs (id, title, artist, album, artist_id, album_id, duration_ms, uri, file_path,
                track_number, year, date_modified, artwork_uri, is_enriched, lyrics, disc_number, composer, genre,
                is_favorite, bpm, file_size, codec, sample_rate, bitrate, channels, bit_depth, rating, raw_artist, raw_album_artist,
                raw_album, is_compilation)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, args)
    }
}

/// Duration and format of an audio file, from its own headers (AVAudioFile).
struct AudioFormatInfo: Equatable {
    var durationMs: Int64 = 0
    var sampleRate = 0
    var channels = 2
    var bitrate = 0
    var bitDepth = 0
    var codec: String?

    static func read(_ url: URL, fileSize: Int64) -> AudioFormatInfo {
        var info = AudioFormatInfo()
        info.codec = codecName(url)
        if DecodedAudioSource.requiresDecoder(url), let data = try? DecodedAudioSource.inspect(url) {
            info.codec = data["codec"] as? String ?? "Ogg"
            info.sampleRate = (data["sampleRate"] as? NSNumber)?.intValue ?? 0
            info.channels = (data["channels"] as? NSNumber)?.intValue ?? 0
            let frames = (data["frames"] as? NSNumber)?.doubleValue ?? 0
            let ms = info.sampleRate > 0 ? frames / Double(info.sampleRate) * 1000 : 0
            info.durationMs = ms.isFinite && ms > 0 && ms < Double(Int64.max) ? Int64(ms) : 0
            info.bitrate = info.durationMs > 0 ? Int(Double(fileSize) * 8000 / Double(info.durationMs)) : 0
            return info
        }
        guard let file = try? AVAudioFile(forReading: url) else { return info }
        let desc = file.fileFormat.streamDescription.pointee
        info.codec = MediaFormats.codecName(desc.mFormatID)
        info.bitDepth = MediaFormats.bitDepth(
            formatID: desc.mFormatID,
            flags: desc.mFormatFlags,
            bitsPerChannel: desc.mBitsPerChannel
        ) ?? 0
        let rate = file.fileFormat.sampleRate
        info.sampleRate = Int(rate)
        info.channels = Int(file.fileFormat.channelCount)
        if rate > 0 {
            info.durationMs = Int64(Double(file.length) / rate * 1000)
        }
        if info.durationMs > 0 {
            info.bitrate = Int(Double(fileSize) * 8 / (Double(info.durationMs) / 1000))
        }
        return info
    }

    private static func codecName(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "mp3": return "MP3"
        case "ogg", "oga": return "Ogg Vorbis"
        case "opus": return "Opus"
        case "flac": return "FLAC"
        case "wav", "wave": return "WAV"
        case "aif", "aiff", "aifc": return "AIFF"
        case "caf": return "CAF"
        default: return "AAC/ALAC"
        }
    }
}

extension LibraryPaths {
    static func relativePath(of url: URL, in folder: URL) -> String? {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        let full = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard full.hasPrefix(base + "/") else { return nil }
        return String(full.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}
