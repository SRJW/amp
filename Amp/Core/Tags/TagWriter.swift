import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A tag edit for one audio file. Nil fields are left exactly as they are in the file; only
/// non-nil fields are written, and the clear flags remove a field.
struct TagWriteRequest: Equatable, Codable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var year: Int?
    /// A full or partial release date ("2010-11-19", "2010-11", "2010") written as the date tag;
    /// takes the place of [year].
    var releaseDate: String?
    /// One or more genres ("Electronic; Synth-pop"), kept as separate values where the format allows it.
    var genre: String?
    var trackNumber: Int?
    var discNumber: Int?
    var bpm: Int?
    var lyrics: String?
    var artwork: Data?
    var clearTitle = false
    var clearArtist = false
    var clearAlbum = false
    var clearYear = false
    var clearGenre = false
    var clearArtwork = false
    var albumArtist: String?
    var composer: String?
    var trackTotal: Int?
    var discTotal: Int?
    var rating: Int?
    var isCompilation: Bool?
    var isPodcast: Bool?
    var mediaKind: MediaKind?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var clearAlbumArtist = false
    var clearComposer = false
    var clearTrackNumber = false
    var clearTrackTotal = false
    var clearDiscNumber = false
    var clearDiscTotal = false
    var clearBpm = false
    var clearLyrics = false
    var clearRating = false
    var clearMediaKind = false
    var clearSeasonNumber = false
    var clearEpisodeNumber = false
    var extended: [ExtendedTagKey: String] = [:]

    var hasChanges: Bool {
        title != nil || artist != nil || album != nil || year != nil || releaseDate != nil || genre != nil
            || trackNumber != nil || discNumber != nil || bpm != nil || lyrics != nil || artwork != nil
            || clearTitle || clearArtist || clearAlbum || clearYear || clearGenre || clearArtwork
            || albumArtist != nil || composer != nil || trackTotal != nil || discTotal != nil
            || rating != nil || isCompilation != nil || isPodcast != nil || mediaKind != nil
            || seasonNumber != nil || episodeNumber != nil
            || clearAlbumArtist || clearComposer || clearTrackNumber || clearTrackTotal
            || clearDiscNumber || clearDiscTotal || clearBpm
            || clearLyrics || clearRating || clearMediaKind || clearSeasonNumber || clearEpisodeNumber
            || !extended.isEmpty
    }

    /// The date tag value to write, if any.
    var dateValue: String? { releaseDate ?? year.map(String.init) }

    /// The genres to write, or nil when the request sets none.
    var genres: [String]? {
        let parsed = Genres.parse(genre)
        return parsed.isEmpty ? nil : parsed
    }

    /// What happens to a text field: kept, set, or removed (a blank value removes it too).
    func change(_ value: String?, cleared: Bool) -> TextChange {
        if cleared || value?.trimmed.isEmpty == true { return .remove }
        return value.map { .set($0) } ?? .keep
    }

    func extendedChange(_ key: ExtendedTagKey) -> TextChange {
        guard let value = extended[key] else { return .keep }
        return value.trimmed.isEmpty ? .remove : .set(value)
    }

    enum TextChange: Equatable {
        case keep
        case set(String)
        case remove
    }
}

enum TagWriteError: LocalizedError, Equatable {
    case nothingToWrite
    case unsupportedFormat(String)
    case unreadable(String)
    case verificationFailed(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .nothingToWrite: "Nothing to write."
        case .unsupportedFormat(let detail): "This file's format can't be tagged (\(detail))."
        case .unreadable(let detail): "The file couldn't be read (\(detail))."
        case .verificationFailed(let detail): "Tags couldn't be written: \(detail). The file was not changed."
        case .io(let detail): "The file couldn't be saved (\(detail))."
        }
    }
}

/// Writes tags into MP3 (ID3v2.4), MP4/M4A (iTunes atoms), FLAC (Vorbis comments, PICTURE),
/// WAV (RIFF "id3 " + LIST/INFO) and AIFF/AIFC (FORM "ID3 ").
/// The original is never touched until a verified edited copy exists:
///  1. the file is rewritten into a temporary copy next to it, with only the requested changes;
///  2. the copy is read back with [TagReader] and every requested field checked;
///  3. the copy replaces the original in one atomic swap.
/// Audio data is copied byte for byte; tags the request doesn't name are kept.
enum TagWriter {
    /// Embedded artwork fits up to 3000x3000 px (Apple Music max square cover) and is saved as JPEG.
    static let maxArtworkPixels = 3000

    static func write(_ request: TagWriteRequest, to url: URL, requiringComplete fields: Set<MetadataField> = [], artworkPrepared: Bool = false) throws {
        guard request.hasChanges else { throw TagWriteError.nothingToWrite }
        var request = request
        if !artworkPrepared, let artwork = request.artwork { request.artwork = ArtworkEncoder.prepare(artwork) }
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).\(url.pathExtension)")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let input = try? FileHandle(forReadingFrom: url) else { throw TagWriteError.unreadable("can't open") }
        defer { try? input.close() }
        let source = ByteSource(file: input)
        guard FileManager.default.createFile(atPath: temp.path, contents: nil),
              let output = try? FileHandle(forWritingTo: temp)
        else { throw TagWriteError.io("can't create a temporary copy") }
        do {
            defer { try? output.close() }
            switch format(of: url, source) {
            case .mp3: try ID3Writer.rewrite(source, request, into: output)
            case .mp4: try MP4Writer.rewrite(source, request, into: output)
            case .flac: try FLACWriter.rewrite(source, request, into: output)
            case .wav: try RIFFWriter.rewrite(source, request, into: output)
            case .aiff: try AIFFWriter.rewrite(source, request, into: output)
            case .other(let ext): throw TagWriteError.unsupportedFormat(ext.isEmpty ? "unknown" : ext)
            }
        }
        try verify(temp, request)
        let missing = MetadataCompleteness.missing(TagReader.read(temp), fields: fields)
        guard missing.isEmpty else {
            throw TagWriteError.verificationFailed("selected tags remain missing: " + missing.map(\.displayName).joined(separator: ", "))
        }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            throw TagWriteError.io(error.localizedDescription)
        }
    }

    enum Format: Equatable {
        case mp3, mp4, flac, wav, aiff
        case other(String)
    }

    static func format(of url: URL, _ source: ByteSource) -> Format {
        let ext = url.pathExtension.lowercased()
        let head = source.read(12, at: 0)
        switch ext {
        case "mp3": return .mp3
        case "m4a", "mp4", "aac", "alac", "m4b": return head.ascii(4, 4) == "ftyp" ? .mp4 : .other(ext)
        case "flac": return .flac
        case "wav", "wave": return head.ascii(0, 4) == "RIFF" ? .wav : .other(ext)
        case "aif", "aiff", "aifc":
            return head.ascii(0, 4) == "FORM" && (head.ascii(8, 4) == "AIFF" || head.ascii(8, 4) == "AIFC") ? .aiff : .other(ext)
        default: return .other(ext)
        }
    }

    /// Re-reads the edited copy so a silently broken write never reaches the original.
    static func verify(_ url: URL, _ request: TagWriteRequest) throws {
        let tags = TagReader.read(url)
        func check(_ name: String, _ actual: String?, _ change: TagWriteRequest.TextChange) throws {
            switch change {
            case .keep: return
            case .remove:
                if let actual, !actual.isEmpty { throw TagWriteError.verificationFailed("\(name) still reads '\(actual)' after removing it") }
            case .set(let value):
                if actual != value.trimmed { throw TagWriteError.verificationFailed("wrote \(name) '\(value)', the file reads '\(actual ?? "")'") }
            }
        }
        try check("title", tags.title, request.change(request.title, cleared: request.clearTitle))
        try check("artist", tags.artist, request.change(request.artist, cleared: request.clearArtist))
        try check("album", tags.album, request.change(request.album, cleared: request.clearAlbum))
        try check("album artist", tags.albumArtist, request.change(request.albumArtist, cleared: request.clearAlbumArtist))
        try check("composer", tags.composer, request.change(request.composer, cleared: request.clearComposer))
        if request.clearYear {
            if tags.dateText != nil { throw TagWriteError.verificationFailed("the date still reads '\(tags.dateText!)' after removing it") }
        } else if let date = request.dateValue, tags.dateText != date {
            // A format that changes the date would store one nobody gave: refuse instead.
            throw TagWriteError.verificationFailed("wrote the date '\(date)', the file reads '\(tags.dateText ?? "")'")
        }
        if request.clearGenre {
            if !tags.genres.isEmpty { throw TagWriteError.verificationFailed("genres remain after removing them") }
        } else if let genres = request.genres, tags.genres != genres {
            throw TagWriteError.verificationFailed("wrote genres \(genres), the file reads \(tags.genres)")
        }
        if request.clearBpm {
            if usableBpm(tags.bpmText) != nil { throw TagWriteError.verificationFailed("BPM remains after removing it") }
        } else if let bpm = request.bpm, usableBpm(tags.bpmText) != bpm {
            throw TagWriteError.verificationFailed("wrote BPM \(bpm), the file reads '\(tags.bpmText ?? "")'")
        }
        if request.clearTrackNumber {
            if tags.trackNumber != nil { throw TagWriteError.verificationFailed("track number remains after removing it") }
        } else if let track = request.trackNumber, tags.trackNumber != track {
            throw TagWriteError.verificationFailed("wrote track \(track), the file reads \(tags.trackNumber.map(String.init) ?? "none")")
        }
        if request.clearTrackTotal {
            if tags.trackTotal != nil { throw TagWriteError.verificationFailed("track total remains after removing it") }
        } else if let total = request.trackTotal, tags.trackTotal != total {
            throw TagWriteError.verificationFailed("wrote track total \(total), the file reads \(tags.trackTotal.map(String.init) ?? "none")")
        }
        if request.clearDiscNumber {
            if tags.discNumber != nil { throw TagWriteError.verificationFailed("disc number remains after removing it") }
        } else if let disc = request.discNumber, tags.discNumber != disc {
            throw TagWriteError.verificationFailed("wrote disc \(disc), the file reads \(tags.discNumber.map(String.init) ?? "none")")
        }
        if request.clearDiscTotal {
            if tags.discTotal != nil { throw TagWriteError.verificationFailed("disc total remains after removing it") }
        } else if let total = request.discTotal, tags.discTotal != total {
            throw TagWriteError.verificationFailed("wrote disc total \(total), the file reads \(tags.discTotal.map(String.init) ?? "none")")
        }
        if request.clearLyrics {
            if let existing = tags.lyrics, !existing.trimmed.isEmpty { throw TagWriteError.verificationFailed("lyrics remain after removing them") }
        } else if let lyrics = request.lyrics, !lyrics.trimmed.isEmpty, tags.lyrics?.trimmed != lyrics.trimmed {
            throw TagWriteError.verificationFailed("the lyrics didn't read back")
        }
        if request.clearRating {
            if tags.rating != nil { throw TagWriteError.verificationFailed("rating remains after removing it") }
        } else if let rating = request.rating, (1...5).contains(rating), tags.rating != rating {
            throw TagWriteError.verificationFailed("wrote rating \(rating), the file reads \(tags.rating.map(String.init) ?? "none")")
        }
        if let compilation = request.isCompilation, tags.isCompilation != compilation {
            throw TagWriteError.verificationFailed("compilation flag didn't match")
        }
        if let podcast = request.isPodcast, tags.isPodcast != podcast {
            throw TagWriteError.verificationFailed("podcast flag didn't match")
        }
        if request.clearMediaKind {
            if tags.mediaKind != nil { throw TagWriteError.verificationFailed("media kind remains after removing it") }
        } else if let mediaKind = request.mediaKind, tags.mediaKind != mediaKind {
            throw TagWriteError.verificationFailed("wrote media kind \(mediaKind.displayName), the file reads '\(tags.mediaKind?.displayName ?? "")'")
        }
        if request.clearSeasonNumber {
            if tags.seasonNumber != nil { throw TagWriteError.verificationFailed("season number remains after removing it") }
        } else if let season = request.seasonNumber, tags.seasonNumber != season {
            throw TagWriteError.verificationFailed("wrote season \(season), the file reads \(tags.seasonNumber.map(String.init) ?? "none")")
        }
        if request.clearEpisodeNumber {
            if tags.episodeNumber != nil { throw TagWriteError.verificationFailed("episode number remains after removing it") }
        } else if let episode = request.episodeNumber, tags.episodeNumber != episode {
            throw TagWriteError.verificationFailed("wrote episode \(episode), the file reads \(tags.episodeNumber.map(String.init) ?? "none")")
        }
        for key in request.extended.keys {
            try check(key.rawValue, tags.extended[key], request.extendedChange(key))
        }
        if request.clearArtwork, tags.hasArtwork { throw TagWriteError.verificationFailed("artwork remains after removing it") }
        if let artwork = request.artwork, TagReader.artwork(url) != artwork {
            throw TagWriteError.verificationFailed("the artwork didn't read back")
        }
    }

    /// Copies [source] from [offset] to its end into [output], in chunks.
    static func copyRest(_ source: ByteSource, from offset: UInt64, to end: UInt64? = nil, into output: FileHandle) throws {
        let stop = end ?? source.size
        var position = offset
        let chunk = 4 * 1024 * 1024
        while position < stop {
            let data = source.read(Int(min(UInt64(chunk), stop - position)), at: position)
            guard !data.isEmpty else { throw TagWriteError.unreadable("the audio data ended early") }
            try output.write(contentsOf: data)
            position += UInt64(data.count)
        }
    }
}

/// Artwork as it is embedded: scaled to fit [TagWriter.maxArtworkPixels], JPEG.
enum ArtworkEncoder {
    static func prepare(_ data: Data) -> Data {
        // Keep clean binary JPEG bytes untouched when already within 3000x3000 px and reasonable size
        // (e.g. Apple Music /3000x3000bb.jpg), avoiding generation loss; transcode WebP/PNG/HEIC or resize larger files to JPG.
        let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF])
        let dims = pixelSize(data)
        if isJPEG,
           dims.width > 0, dims.height > 0,
           max(dims.width, dims.height) <= TagWriter.maxArtworkPixels,
           data.count <= 4 * 1024 * 1024 {
            return data
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return data }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: TagWriter.maxArtworkPixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return data }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return data }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.90] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : data
    }

    static func mimeType(_ data: Data) -> String {
        data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? "image/png" : "image/jpeg"
    }

    static func pixelSize(_ data: Data) -> (width: Int, height: Int) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return (0, 0) }
        return (properties[kCGImagePropertyPixelWidth] as? Int ?? 0, properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
    }
}

// MARK: - Byte helpers

extension Data {
    static func be32(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 24), UInt8(truncatingIfNeeded: value >> 16),
              UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    static func be64(_ value: UInt64) -> Data {
        be32(Int(value >> 32)) + be32(Int(value & 0xFFFF_FFFF))
    }

    static func le32(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8),
              UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    static func be24(_ value: Int) -> Data {
        Data([UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)])
    }

    static func syncsafe(_ value: Int) -> Data {
        Data([UInt8((value >> 21) & 0x7F), UInt8((value >> 14) & 0x7F), UInt8((value >> 7) & 0x7F), UInt8(value & 0x7F)])
    }
}

// MARK: - ID3v2.4

/// Rewrites an MP3's ID3v2 tag as ID3v2.4, keeping every frame the request doesn't touch.
enum ID3Writer {
    struct Frame: Equatable {
        let id: String
        var data: Data
    }

    /// Padding left in the new tag, so later edits by other apps can happen in place.
    static let padding = 2048

    static func rewrite(_ source: ByteSource, _ request: TagWriteRequest, into output: FileHandle) throws {
        let existing = try readFrames(source)
        var frames = existing.frames
        if existing.audioStart == 0, let v1 = ID3.readV1(source) { frames = seed(from: v1) }
        frames = apply(request, to: frames)
        try output.write(contentsOf: tag(frames))
        // An ID3v1 tag at the end is dropped: its fields now live in the v2 tag (and an old v1
        // title would otherwise come back after the v2 one is cleared).
        let end = source.size >= 128 && source.read(3, at: source.size - 128).ascii(0, 3) == "TAG" ? source.size - 128 : source.size
        try TagWriter.copyRest(source, from: existing.audioStart, to: end, into: output)
    }

    /// The frames of the file's ID3v2 tag (as v2.4 frames) and where the audio starts.
    static func readFrames(_ source: ByteSource) throws -> (frames: [Frame], audioStart: UInt64) {
        let header = source.read(10, at: 0)
        guard header.count == 10, header.ascii(0, 3) == "ID3" else { return ([], 0) }
        let major = Int(header.byte(3))
        let flags = header.byte(5)
        let size = ID3.syncsafe(header, 6)
        let footer: UInt64 = major == 4 && flags & 0x10 != 0 ? 10 : 0
        let audioStart = 10 + UInt64(size) + footer
        guard major == 3 || major == 4 else {
            throw TagWriteError.unsupportedFormat("ID3v2.\(major) tag; save it as ID3v2.3 or 2.4 in another app first")
        }
        var body = source.read(size, at: 10)
        guard body.count == size else { throw TagWriteError.unreadable("the ID3 tag is cut short") }
        if flags & 0x80 != 0 && major == 3 { body = ID3.deunsynchronise(body) }
        var position = 0
        if flags & 0x40 != 0 { position = major == 3 ? Int(body.uint32BE(0)) + 4 : ID3.syncsafe(body, 0) }
        var frames: [Frame] = []
        var tyer: String?
        var tdat: String?
        while position + 10 <= body.count {
            let id = body.ascii(position, 4)
            guard id.count == 4, id.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }) else { break }
            let frameSize = major == 3 ? Int(body.uint32BE(position + 4)) : ID3.syncsafe(body, position + 4)
            let frameFlags = body.uint16BE(position + 8)
            let start = position + 10
            guard frameSize >= 0, start + frameSize <= body.count else { break }
            position = start + frameSize
            var data = body.slice(start, frameSize)
            if major == 3 {
                if frameFlags & 0x00C0 != 0 { continue } // compressed or encrypted: can't be carried over
                if frameFlags & 0x0020 != 0, data.count >= 1 { data = data.slice(1, data.count - 1) } // grouping id
            } else {
                if frameFlags & 0x000C != 0 { continue }
                if frameFlags & 0x0002 != 0 || flags & 0x80 != 0 { data = ID3.deunsynchronise(data) }
                if frameFlags & 0x0040 != 0, data.count >= 1 { data = data.slice(1, data.count - 1) }
                if frameFlags & 0x0001 != 0, data.count >= 4 { data = data.slice(4, data.count - 4) }
            }
            switch id {
            // ID3v2.3 date frames become one v2.4 TDRC.
            case "TYER": tyer = ID3.text(data)
            case "TDAT": tdat = ID3.text(data)
            case "TIME", "TRDA", "TSIZ": continue
            case "TORY": frames.append(Frame(id: "TDOR", data: data))
            default: frames.append(Frame(id: id, data: data))
            }
        }
        if let tyer, !frames.contains(where: { $0.id == "TDRC" }) {
            var date = tyer
            if let tdat, tdat.count == 4, let day = Int(tdat.prefix(2)), let month = Int(tdat.suffix(2)),
               (1...12).contains(month), (1...31).contains(day) {
                date += String(format: "-%02d-%02d", month, day)
            }
            frames.append(text("TDRC", date))
        }
        return (frames, audioStart)
    }

    /// Frames for a file that only has an ID3v1 tag, so its values aren't lost.
    static func seed(from v1: FileTags) -> [Frame] {
        var frames: [Frame] = []
        if let title = v1.title { frames.append(text("TIT2", title)) }
        if let artist = v1.artist { frames.append(text("TPE1", artist)) }
        if let album = v1.album { frames.append(text("TALB", album)) }
        if let year = v1.year { frames.append(text("TDRC", String(year))) }
        if let track = v1.trackNumber { frames.append(text("TRCK", String(track))) }
        if !v1.genres.isEmpty { frames.append(texts("TCON", v1.genres)) }
        return frames
    }

    static func apply(_ request: TagWriteRequest, to original: [Frame]) -> [Frame] {
        var frames = original
        func replace(_ id: String, with frame: Frame) {
            // The new frame takes the place of the first old one; any duplicates go.
            if let index = frames.firstIndex(where: { $0.id == id }) {
                frames.removeAll { $0.id == id }
                frames.insert(frame, at: min(index, frames.count))
            } else {
                frames.append(frame)
            }
        }
        func setText(_ id: String, _ change: TagWriteRequest.TextChange) {
            switch change {
            case .keep: return
            case .remove: frames.removeAll { $0.id == id }
            case .set(let value): replace(id, with: text(id, value.trimmed))
            }
        }
        setText("TIT2", request.change(request.title, cleared: request.clearTitle))
        setText("TPE1", request.change(request.artist, cleared: request.clearArtist))
        setText("TPE2", request.change(request.albumArtist, cleared: request.clearAlbumArtist))
        setText("TALB", request.change(request.album, cleared: request.clearAlbum))
        setText("TCOM", request.change(request.composer, cleared: request.clearComposer))
        if request.clearYear {
            frames.removeAll { ["TDRC", "TYER", "TDAT", "TDOR", "TORY"].contains($0.id) }
        } else if let date = request.dateValue {
            replace("TDRC", with: text("TDRC", date))
        }
        if request.clearGenre {
            frames.removeAll { $0.id == "TCON" }
        } else if let genres = request.genres {
            replace("TCON", with: texts("TCON", genres))
        }
        func updatePosition(_ id: String, number: Int?, clearNumber: Bool, total: Int?, clearTotal: Bool) {
            guard number != nil || clearNumber || total != nil || clearTotal else { return }
            let existingParts = frames.first { $0.id == id }
                .flatMap { ID3.text($0.data) }?
                .split(separator: "/", maxSplits: 1)
                .map(String.init) ?? []
            let oldNum = TagReader.leadingNumber(existingParts.first)
            let oldTot = existingParts.count > 1 ? TagReader.leadingNumber(existingParts[1]) : nil
            let newNum = clearNumber ? nil : (number ?? oldNum)
            let newTot: Int?
            if clearTotal {
                newTot = nil
            } else if let total {
                newTot = total > 0 ? total : nil
            } else if let number {
                newTot = oldTot.flatMap { $0 >= number ? $0 : nil }
            } else {
                newTot = oldTot
            }
            if let newNum {
                replace(id, with: text(id, newTot.map { "\(newNum)/\($0)" } ?? String(newNum)))
            } else if let newTot {
                replace(id, with: text(id, "0/\(newTot)"))
            } else {
                frames.removeAll { $0.id == id }
            }
        }
        updatePosition("TRCK", number: request.trackNumber, clearNumber: request.clearTrackNumber, total: request.trackTotal, clearTotal: request.clearTrackTotal)
        if request.clearBpm {
            frames.removeAll { $0.id == "TBPM" }
        } else if let bpm = request.bpm {
            replace("TBPM", with: text("TBPM", String(bpm)))
        }
        updatePosition("TPOS", number: request.discNumber, clearNumber: request.clearDiscNumber, total: request.discTotal, clearTotal: request.clearDiscTotal)
        if request.clearLyrics {
            frames.removeAll { $0.id == "USLT" }
        } else if let lyrics = request.lyrics, !lyrics.trimmed.isEmpty {
            frames.removeAll { $0.id == "USLT" }
            frames.append(Frame(id: "USLT", data: Data([3]) + Data("eng".utf8) + Data([0]) + Data(lyrics.utf8)))
        }
        if let compilation = request.isCompilation {
            if compilation { replace("TCMP", with: text("TCMP", "1")) }
            else { frames.removeAll { $0.id == "TCMP" } }
        }
        if let podcast = request.isPodcast {
            if podcast { replace("PCST", with: Frame(id: "PCST", data: Data([0, 0, 0, 0]))) }
            else { frames.removeAll { $0.id == "PCST" } }
        }
        if request.clearRating || request.rating == 0 {
            frames.removeAll { $0.id == "POPM" }
        } else if let stars = request.rating, (1...5).contains(stars) {
            let existingPopm = frames.first { $0.id == "POPM" }.flatMap { ID3.popmInfo($0.data) }
            let email = Data((existingPopm?.email ?? "").utf8)
            let counter = (existingPopm?.counter.isEmpty == false) ? existingPopm!.counter : Data([0, 0, 0, 0])
            let ratingByte = ID3.popmByte(forStars: stars)
            replace("POPM", with: Frame(id: "POPM", data: email + Data([0, ratingByte]) + counter))
        }

        // Standard text frames
        setText("TOPE", request.extendedChange(.originalArtist))
        setText("TCOP", request.extendedChange(.copyright))
        setText("TENC", request.extendedChange(.encodedBy))
        setText("TMOO", request.extendedChange(.mood))
        setText("TPE3", request.extendedChange(.conductor))
        setText("TEXT", request.extendedChange(.lyricist))
        setText("TOLY", request.extendedChange(.originalLyricist))
        setText("TPUB", request.extendedChange(.label))
        setText("TPE4", request.extendedChange(.remixedBy))
        setText("TRSN", request.extendedChange(.radioStationName))
        setText("TSRC", request.extendedChange(.isrc))
        setText("TKEY", request.extendedChange(.initialKey))
        setText("TIT1", request.extendedChange(.grouping))
        setText("TIT3", request.extendedChange(.subtitle))
        setText("TDRL", request.extendedChange(.releaseTime))
        setText("TCAT", request.extendedChange(.podcastCategory))
        setText("TDES", request.extendedChange(.podcastDescription))
        setText("TGID", request.extendedChange(.podcastId))
        setText("TSOT", request.extendedChange(.sortTitle))
        setText("TSOP", request.extendedChange(.sortArtist))
        setText("TSO2", request.extendedChange(.sortAlbumArtist))
        setText("TSOA", request.extendedChange(.sortAlbum))
        setText("TSOC", request.extendedChange(.sortComposer))

        // Standard URL frames (raw ASCII/UTF-8 bytes, no encoding prefix)
        func setURL(_ id: String, _ change: TagWriteRequest.TextChange) {
            switch change {
            case .keep: return
            case .remove: frames.removeAll { $0.id == id }
            case .set(let value): replace(id, with: Frame(id: id, data: Data(value.trimmed.utf8)))
            }
        }
        setURL("WOAF", request.extendedChange(.audioFileWebpage))
        setURL("WOAR", request.extendedChange(.artistWebpage))
        setURL("WOAS", request.extendedChange(.audioSourceWebpage))
        setURL("WORS", request.extendedChange(.radioStationWebpage))
        setURL("WCOM", request.extendedChange(.buyCDWebpage))
        setURL("WFED", request.extendedChange(.podcastUrl))

        // WXXX (user-defined URL with empty description, preserving any named WXXX frames)
        switch request.extendedChange(.url) {
        case .keep: break
        case .remove:
            frames.removeAll { $0.id == "WXXX" && (ID3.wxxxPair($0.data)?.description.isEmpty ?? true) }
        case .set(let value):
            let newFrame = Frame(id: "WXXX", data: Data([0, 0]) + Data(value.trimmed.utf8))
            if let index = frames.firstIndex(where: { $0.id == "WXXX" && (ID3.wxxxPair($0.data)?.description.isEmpty ?? true) }) {
                frames.removeAll { $0.id == "WXXX" && (ID3.wxxxPair($0.data)?.description.isEmpty ?? true) }
                frames.insert(newFrame, at: min(index, frames.count))
            } else {
                frames.append(newFrame)
            }
        }

        // COMM (comment with empty description, preserving internal iTunes frames like iTunNORM)
        switch request.extendedChange(.comment) {
        case .keep: break
        case .remove:
            frames.removeAll {
                $0.id == "COMM" && !(ID3.commentPair($0.data)?.description.lowercased().hasPrefix("itun") ?? false)
            }
        case .set(let value):
            let newFrame = Frame(id: "COMM", data: Data([3]) + Data("eng".utf8) + Data([0]) + Data(value.trimmed.utf8))
            let predicate: (Frame) -> Bool = {
                $0.id == "COMM" && !(ID3.commentPair($0.data)?.description.lowercased().hasPrefix("itun") ?? false)
            }
            if let index = frames.firstIndex(where: predicate) {
                frames.removeAll(where: predicate)
                frames.insert(newFrame, at: min(index, frames.count))
            } else {
                frames.append(newFrame)
            }
        }

        // TXXX user-defined frames matched by description
        func setTXXX(_ description: String, _ change: TagWriteRequest.TextChange) {
            guard change != .keep else { return }
            let matches: (Frame) -> Bool = {
                $0.id == "TXXX" && ID3.txxxPair($0.data)?.description.caseInsensitiveCompare(description) == .orderedSame
            }
            switch change {
            case .keep: break
            case .remove:
                frames.removeAll(where: matches)
            case .set(let value):
                let newFrame = Frame(id: "TXXX", data: Data([3]) + Data(description.utf8) + Data([0]) + Data(value.trimmed.utf8))
                if let index = frames.firstIndex(where: matches) {
                    frames.removeAll(where: matches)
                    frames.insert(newFrame, at: min(index, frames.count))
                } else {
                    frames.append(newFrame)
                }
            }
        }
        setTXXX("CATALOGNUMBER", request.extendedChange(.catalogNumber))
        if request.clearMediaKind {
            setTXXX("ITUNESMEDIATYPE", .remove)
        } else if let kind = request.mediaKind {
            setTXXX("ITUNESMEDIATYPE", .set(kind.displayName))
        }
        setTXXX("TVSHOW", request.extendedChange(.showTitle))
        if request.clearSeasonNumber {
            setTXXX("TVSEASON", .remove)
        } else if let season = request.seasonNumber {
            setTXXX("TVSEASON", .set(String(season)))
        }
        setTXXX("TVEPISODEID", request.extendedChange(.episodeId))
        if request.clearEpisodeNumber {
            setTXXX("TVEPISODE", .remove)
        } else if let episode = request.episodeNumber {
            setTXXX("TVEPISODE", .set(String(episode)))
        }
        setTXXX("SHOWSORT", request.extendedChange(.sortShow))
        if request.clearArtwork {
            frames.removeAll { $0.id == "APIC" }
        } else if let artwork = request.artwork {
            frames.removeAll { $0.id == "APIC" }
            let mime = Data(ArtworkEncoder.mimeType(artwork).utf8)
            frames.append(Frame(id: "APIC", data: Data([3]) + mime + Data([0, 3, 0]) + artwork))
        }
        return frames
    }

    static func text(_ id: String, _ value: String) -> Frame { Frame(id: id, data: Data([3]) + Data(value.utf8)) }

    /// A v2.4 text frame with several values (NUL-separated).
    static func texts(_ id: String, _ values: [String]) -> Frame {
        Frame(id: id, data: Data([3]) + Data(values.joined(separator: "\u{0}").utf8))
    }

    static func tag(_ frames: [Frame]) -> Data {
        var body = Data()
        for frame in frames where !frame.data.isEmpty {
            body += Data(frame.id.utf8) + Data.syncsafe(frame.data.count) + Data([0, 0]) + frame.data
        }
        body += Data(repeating: 0, count: padding)
        return Data("ID3".utf8) + Data([4, 0, 0]) + Data.syncsafe(body.count) + body
    }
}

// MARK: - MP4

/// Rewrites an MP4's moov › udta › meta › ilst, moving chunk offsets when moov sits before the media data.
enum MP4Writer {
    struct Box {
        let type: String
        let offset: UInt64
        let size: UInt64
        let headerSize: UInt64
        var end: UInt64 { offset + size }
    }

    /// Top-level boxes of the file.
    static func topLevel(_ source: ByteSource) throws -> [Box] {
        var boxes: [Box] = []
        var offset: UInt64 = 0
        while offset + 8 <= source.size {
            let header = source.read(16, at: offset)
            var size = UInt64(header.uint32BE(0))
            var headerSize: UInt64 = 8
            if size == 1 {
                size = header.uint64BE(8)
                headerSize = 16
            } else if size == 0 {
                size = source.size - offset
            }
            guard size >= headerSize, offset + size <= source.size else { throw TagWriteError.unreadable("a broken MP4 box") }
            boxes.append(Box(type: header.ascii(4, 4), offset: offset, size: size, headerSize: headerSize))
            offset += size
        }
        return boxes
    }

    static func rewrite(_ source: ByteSource, _ request: TagWriteRequest, into output: FileHandle) throws {
        let boxes = try topLevel(source)
        guard let moov = boxes.first(where: { $0.type == "moov" }) else { throw TagWriteError.unreadable("no moov box") }
        guard !boxes.contains(where: { $0.type == "moof" }) else { throw TagWriteError.unsupportedFormat("fragmented MP4") }
        guard moov.size < 64 * 1024 * 1024 else { throw TagWriteError.unsupportedFormat("a very large moov box") }
        let oldBody = source.read(Int(moov.size - moov.headerSize), at: moov.offset + moov.headerSize)
        var newBody = try rebuildMoov(oldBody, request)
        let mediaAfter = boxes.contains { $0.type == "mdat" && $0.offset > moov.offset }
        let delta = Int64(newBody.count + 8) - Int64(moov.size)
        if mediaAfter && delta != 0 { newBody = try shiftChunkOffsets(newBody, after: moov.end, by: delta) }
        try TagWriter.copyRest(source, from: 0, to: moov.offset, into: output)
        try output.write(contentsOf: Data.be32(newBody.count + 8) + Data("moov".utf8) + newBody)
        try TagWriter.copyRest(source, from: moov.end, into: output)
    }

    /// Children of a container body: (type, full box bytes).
    static func children(_ body: Data) throws -> [(type: String, box: Data)] {
        var out: [(type: String, box: Data)] = []
        var position = 0
        while position + 8 <= body.count {
            var size = Int(body.uint32BE(position))
            if size == 1 { size = Int(body.uint64BE(position + 8)) } else if size == 0 { size = body.count - position }
            guard size >= 8, position + size <= body.count else { throw TagWriteError.unreadable("a broken MP4 box") }
            out.append((type: body.ascii(position + 4, 4), box: body.slice(position, size)))
            position += size
        }
        return out
    }

    static func box(_ type: String, _ body: Data) -> Data { Data.be32(body.count + 8) + Data(type.utf8) + body }

    /// The body of an MP4 box (after its 8-byte header, or 16-byte extended-size header).
    static func body(_ box: Data) -> Data {
        let header = box.count >= 16 && box.uint32BE(0) == 1 ? 16 : 8
        return box.slice(header, max(0, box.count - header))
    }

    static func rebuildMoov(_ moov: Data, _ request: TagWriteRequest) throws -> Data {
        var items = try children(moov)
        var udtaBody = Data()
        if let index = items.firstIndex(where: { $0.type == "udta" }) {
            udtaBody = body(items[index].box)
            items.remove(at: index)
        }
        var udtaChildren = try children(udtaBody)
        var metaBody = Data([0, 0, 0, 0]) + box("hdlr", Data(repeating: 0, count: 8) + Data("mdirappl".utf8) + Data(repeating: 0, count: 9))
        var metaIndex: Int?
        if let index = udtaChildren.firstIndex(where: { $0.type == "meta" }) {
            metaBody = body(udtaChildren[index].box)
            metaIndex = index
        }
        let versionFlags = metaBody.slice(0, 4)
        var metaChildren = try children(metaBody.slice(4, metaBody.count - 4))
        var ilstBody = Data()
        var ilstIndex: Int?
        if let index = metaChildren.firstIndex(where: { $0.type == "ilst" }) {
            ilstBody = body(metaChildren[index].box)
            ilstIndex = index
        }
        let newIlst = box("ilst", try apply(request, to: ilstBody))
        if let ilstIndex { metaChildren[ilstIndex].box = newIlst } else { metaChildren.append((type: "ilst", box: newIlst)) }
        let newMeta = box("meta", versionFlags + metaChildren.map(\.box).reduce(Data(), +))
        if let metaIndex { udtaChildren[metaIndex].box = newMeta } else { udtaChildren.append((type: "meta", box: newMeta)) }
        let newUdta = box("udta", udtaChildren.map(\.box).reduce(Data(), +))
        return items.map(\.box).reduce(Data(), +) + newUdta
    }

    private static let copyright: UInt8 = 0xA9

    static func key(_ name: String) -> Data {
        Data(name.utf8.map { $0 == UInt8(ascii: "@") ? copyright : $0 })
    }

    /// An ilst item holding one data atom of [type] (1 UTF-8, 0 binary, 21 integer, 13 JPEG, 14 PNG).
    static func item(_ name: String, type: Int, _ payload: Data) -> Data {
        let data = box("data", Data.be32(type) + Data.be32(0) + payload)
        return Data.be32(data.count + 8) + key(name) + data
    }

    static func apply(_ request: TagWriteRequest, to ilst: Data) throws -> Data {
        var items = try children(ilst).map { (name: String(decoding: $0.box.slice(4, 4).map { $0 == copyright ? UInt8(ascii: "@") : $0 }, as: UTF8.self), box: $0.box) }
        func set(_ name: String, _ box: Data?) {
            let index = items.firstIndex { $0.name == name }
            items.removeAll { $0.name == name }
            guard let box else { return }
            items.insert((name: name, box: box), at: min(index ?? items.count, items.count))
        }
        func setText(_ name: String, _ change: TagWriteRequest.TextChange) {
            switch change {
            case .keep: return
            case .remove: set(name, nil)
            case .set(let value): set(name, item(name, type: 1, Data(value.trimmed.utf8)))
            }
        }
        setText("@nam", request.change(request.title, cleared: request.clearTitle))
        setText("@ART", request.change(request.artist, cleared: request.clearArtist))
        setText("aART", request.change(request.albumArtist, cleared: request.clearAlbumArtist))
        setText("@alb", request.change(request.album, cleared: request.clearAlbum))
        setText("@wrt", request.change(request.composer, cleared: request.clearComposer))
        if request.clearYear { set("@day", nil) } else if let date = request.dateValue { set("@day", item("@day", type: 1, Data(date.utf8))) }
        if request.clearGenre {
            set("@gen", nil)
            set("gnre", nil)
        } else if let genres = request.genres {
            set("gnre", nil)
            set("@gen", item("@gen", type: 1, Data(genres.joined(separator: Genres.separator).utf8)))
        }
        func updatePair(_ atomName: String, number: Int?, clearNumber: Bool, total: Int?, clearTotal: Bool, includeTrailingZeros: Bool) {
            guard number != nil || clearNumber || total != nil || clearTotal else { return }
            let old = items.first { $0.name == atomName }.map { body($0.box) }
            let oldNum = old.flatMap { $0.count >= 20 ? Int($0.uint16BE(18)).nonZero : nil }
            let oldTot = old.flatMap { $0.count >= 22 ? Int($0.uint16BE(20)).nonZero : nil }
            let newNum = clearNumber ? 0 : (number ?? oldNum ?? 0)
            let newTot: Int
            if clearTotal {
                newTot = 0
            } else if let total {
                newTot = max(0, total)
            } else if let number {
                newTot = (oldTot ?? 0) >= number ? (oldTot ?? 0) : 0
            } else {
                newTot = oldTot ?? 0
            }
            if newNum == 0 && newTot == 0 {
                set(atomName, nil)
                return
            }
            var payload = Data([
                0, 0,
                UInt8((newNum >> 8) & 0xFF), UInt8(newNum & 0xFF),
                UInt8((newTot >> 8) & 0xFF), UInt8(newTot & 0xFF),
            ])
            if includeTrailingZeros { payload += Data([0, 0]) }
            set(atomName, item(atomName, type: 0, payload))
        }
        updatePair("trkn", number: request.trackNumber, clearNumber: request.clearTrackNumber, total: request.trackTotal, clearTotal: request.clearTrackTotal, includeTrailingZeros: true)
        if request.clearBpm {
            set("tmpo", nil)
        } else if let bpm = request.bpm {
            set("tmpo", item("tmpo", type: 21, Data([UInt8(bpm >> 8 & 0xFF), UInt8(bpm & 0xFF)])))
        }
        updatePair("disk", number: request.discNumber, clearNumber: request.clearDiscNumber, total: request.discTotal, clearTotal: request.clearDiscTotal, includeTrailingZeros: false)
        if request.clearLyrics {
            set("@lyr", nil)
        } else if let lyrics = request.lyrics, !lyrics.trimmed.isEmpty {
            set("@lyr", item("@lyr", type: 1, Data(lyrics.utf8)))
        }
        if let compilation = request.isCompilation {
            set("cpil", item("cpil", type: 21, Data([compilation ? 1 : 0])))
        }
        if let podcast = request.isPodcast {
            set("pcst", podcast ? item("pcst", type: 21, Data([1])) : nil)
        }
        if request.clearMediaKind {
            set("stik", nil)
        } else if let kind = request.mediaKind {
            set("stik", item("stik", type: 21, Data([kind.stikCode])))
        }
        if request.clearSeasonNumber {
            set("tvsn", nil)
        } else if let season = request.seasonNumber {
            set("tvsn", item("tvsn", type: 21, Data.be32(season)))
        }
        if request.clearEpisodeNumber {
            set("tves", nil)
        } else if let episode = request.episodeNumber {
            set("tves", item("tves", type: 21, Data.be32(episode)))
        }

        // Standard text atoms
        setText("@cmt", request.extendedChange(.comment))
        setText("cprt", request.extendedChange(.copyright))
        setText("@enc", request.extendedChange(.encodedBy))
        setText("@grp", request.extendedChange(.grouping))
        setText("catg", request.extendedChange(.podcastCategory))
        setText("desc", request.extendedChange(.podcastDescription))
        setText("egid", request.extendedChange(.podcastId))
        setText("purl", request.extendedChange(.podcastUrl))
        setText("tvsh", request.extendedChange(.showTitle))
        setText("tven", request.extendedChange(.episodeId))
        setText("sonm", request.extendedChange(.sortTitle))
        setText("soar", request.extendedChange(.sortArtist))
        setText("soaa", request.extendedChange(.sortAlbumArtist))
        setText("soal", request.extendedChange(.sortAlbum))
        setText("soco", request.extendedChange(.sortComposer))
        setText("sosn", request.extendedChange(.sortShow))

        // Freeform ----:com.apple.iTunes:<NAME> atoms (only touch matching names)
        func setFreeform(_ fieldName: String, _ change: TagWriteRequest.TextChange, aliases: [String] = []) {
            guard change != .keep else { return }
            let targets = Set(([fieldName] + aliases).map { $0.uppercased() })
            let predicate: ((name: String, box: Data)) -> Bool = { entry in
                guard entry.name == "----", let parsed = MP4Tags.freeformItem(body(entry.box)) else { return false }
                return targets.contains(parsed.name.uppercased())
            }
            switch change {
            case .keep: break
            case .remove:
                items.removeAll(where: predicate)
            case .set(let value):
                let mean = box("mean", Data([0, 0, 0, 0]) + Data("com.apple.iTunes".utf8))
                let nameAtom = box("name", Data([0, 0, 0, 0]) + Data(fieldName.utf8))
                let dataAtom = box("data", Data.be32(1) + Data.be32(0) + Data(value.trimmed.utf8))
                let fullBox = box("----", mean + nameAtom + dataAtom)
                if let index = items.firstIndex(where: predicate) {
                    items.removeAll(where: predicate)
                    items.insert((name: "----", box: fullBox), at: min(index, items.count))
                } else {
                    items.append((name: "----", box: fullBox))
                }
            }
        }
        if request.clearRating || request.rating == 0 {
            set("rate", nil)
            setFreeform("RATING", .remove)
        } else if let stars = request.rating, (1...5).contains(stars) {
            set("rate", nil)
            setFreeform("RATING", .set(String(stars * 20)))
        }
        setFreeform("MOOD", request.extendedChange(.mood))
        setFreeform("ORIGARTIST", request.extendedChange(.originalArtist), aliases: ["ORIGINAL ARTIST"])
        setFreeform("URL", request.extendedChange(.url))
        setFreeform("CONDUCTOR", request.extendedChange(.conductor))
        setFreeform("LYRICIST", request.extendedChange(.lyricist))
        setFreeform("ORIGINALLYRICIST", request.extendedChange(.originalLyricist), aliases: ["ORIGINAL LYRICIST"])
        setFreeform("LABEL", request.extendedChange(.label), aliases: ["PUBLISHER"])
        setFreeform("REMIXEDBY", request.extendedChange(.remixedBy), aliases: ["REMIXER"])
        setFreeform("RADIOSTATIONNAME", request.extendedChange(.radioStationName))
        setFreeform("ISRC", request.extendedChange(.isrc))
        setFreeform("CATALOGNUMBER", request.extendedChange(.catalogNumber))
        setFreeform("INITIALKEY", request.extendedChange(.initialKey))
        setFreeform("WWWAUDIOFILE", request.extendedChange(.audioFileWebpage))
        setFreeform("WWWARTIST", request.extendedChange(.artistWebpage))
        setFreeform("WWWAUDIOSOURCE", request.extendedChange(.audioSourceWebpage))
        setFreeform("WWWRADIOSTATION", request.extendedChange(.radioStationWebpage))
        setFreeform("WWWCOMMERCIALINFO", request.extendedChange(.buyCDWebpage))
        setFreeform("SUBTITLE", request.extendedChange(.subtitle))
        setFreeform("RELEASETIME", request.extendedChange(.releaseTime))

        if request.clearArtwork {
            set("covr", nil)
        } else if let artwork = request.artwork {
            set("covr", item("covr", type: ArtworkEncoder.mimeType(artwork) == "image/png" ? 14 : 13, artwork))
        }
        return items.map(\.box).reduce(Data(), +)
    }

    /// Adds [delta] to stco / co64 entries at or after [threshold] under moov › trak › mdia › minf › stbl.
    static func shiftChunkOffsets(_ moov: Data, after threshold: UInt64 = 0, by delta: Int64) throws -> Data {
        try transform(moov, path: ["trak", "mdia", "minf", "stbl"]) { type, box in
            switch type {
            case "stco":
                var out = box
                let count = Int(box.uint32BE(12))
                guard 16 + count * 4 <= box.count else { throw TagWriteError.unreadable("a broken stco box") }
                for i in 0..<count {
                    let at = 16 + i * 4
                    let original = UInt64(box.uint32BE(at))
                    guard original >= threshold else { continue }
                    let moved = Int64(original) + delta
                    guard moved >= 0, moved <= Int64(UInt32.max) else { throw TagWriteError.unsupportedFormat("chunk offsets past 4 GB") }
                    out.replaceSubrange(at..<(at + 4), with: Data.be32(Int(moved)))
                }
                return out
            case "co64":
                var out = box
                let count = Int(box.uint32BE(12))
                guard 16 + count * 8 <= box.count else { throw TagWriteError.unreadable("a broken co64 box") }
                for i in 0..<count {
                    let at = 16 + i * 8
                    let original = box.uint64BE(at)
                    guard original >= threshold else { continue }
                    guard original <= UInt64(Int64.max) else { throw TagWriteError.unsupportedFormat("chunk offset overflow") }
                    let moved = Int64(original) + delta
                    guard moved >= 0 else { throw TagWriteError.unreadable("negative chunk offset") }
                    out.replaceSubrange(at..<(at + 8), with: Data.be64(UInt64(moved)))
                }
                return out
            default:
                return box
            }
        }
    }

    /// Rebuilds [body] with [change] applied to the leaf boxes found by following [path].
    private static func transform(_ body: Data, path: [String], _ change: (String, Data) throws -> Data) throws -> Data {
        var out = Data()
        for child in try children(body) {
            if let next = path.first {
                if child.type == next {
                    out += box(child.type, try transform(Self.body(child.box), path: Array(path.dropFirst()), change))
                } else {
                    out += child.box
                }
            } else {
                out += try change(child.type, child.box)
            }
        }
        return out
    }
}

// MARK: - FLAC

/// Rewrites a FLAC file's metadata blocks: Vorbis comments and pictures change, the rest is kept.
enum FLACWriter {
    static let padding = 4096

    static func rewrite(_ source: ByteSource, _ request: TagWriteRequest, into output: FileHandle) throws {
        var offset: UInt64 = 0
        let head = source.read(10, at: 0)
        if head.ascii(0, 3) == "ID3" { offset = UInt64(ID3.syncsafe(head, 6)) + 10 }
        guard source.read(4, at: offset).ascii(0, 4) == "fLaC" else { throw TagWriteError.unreadable("no FLAC stream marker") }
        let prefix = offset
        offset += 4
        var blocks: [(type: UInt8, body: Data)] = []
        var last = false
        while !last {
            let header = source.read(4, at: offset)
            guard header.count == 4 else { throw TagWriteError.unreadable("the metadata ends early") }
            last = header.byte(0) & 0x80 != 0
            let type = header.byte(0) & 0x7F
            let length = Int(header.uint24BE(1))
            let body = source.read(length, at: offset + 4)
            guard body.count == length else { throw TagWriteError.unreadable("a metadata block is cut short") }
            blocks.append((type: type, body: body))
            offset += 4 + UInt64(length)
        }
        guard blocks.first?.type == 0 else { throw TagWriteError.unreadable("no STREAMINFO block") }
        let existingComments = blocks.first { $0.type == 4 }.map { parseComments($0.body) }
        let comments: (vendor: String, comments: [String]) = existingComments ?? (vendor: "amp", comments: [])
        let newComments = apply(request, to: comments.comments)
        var kept = blocks.filter { $0.type != 4 && $0.type != 1 && !(($0.type == 6) && (request.artwork != nil || request.clearArtwork)) }
        kept.insert((type: 4, body: commentsBlock(vendor: comments.vendor, newComments)), at: 1)
        if let artwork = request.artwork, !request.clearArtwork { kept.append((type: 6, body: pictureBlock(artwork))) }
        kept.append((type: 1, body: Data(repeating: 0, count: padding)))
        try TagWriter.copyRest(source, from: 0, to: prefix, into: output)
        var metadata = Data("fLaC".utf8)
        for (index, block) in kept.enumerated() {
            guard block.body.count < 1 << 24 else { throw TagWriteError.unsupportedFormat("a metadata block over 16 MB") }
            let flag: UInt8 = index == kept.count - 1 ? 0x80 : 0
            metadata += Data([block.type | flag]) + Data.be24(block.body.count) + block.body
        }
        try output.write(contentsOf: metadata)
        try TagWriter.copyRest(source, from: offset, into: output)
    }

    static func parseComments(_ data: Data) -> (vendor: String, comments: [String]) {
        var position = 0
        let vendorLength = Int(data.uint32LE(position))
        position += 4
        let vendor = String(decoding: data.slice(position, vendorLength), as: UTF8.self)
        position += vendorLength
        let count = Int(data.uint32LE(position))
        position += 4
        var comments: [String] = []
        for _ in 0..<min(count, 100_000) {
            guard position + 4 <= data.count else { break }
            let length = Int(data.uint32LE(position))
            position += 4
            guard position + length <= data.count else { break }
            comments.append(String(decoding: data.slice(position, length), as: UTF8.self))
            position += length
        }
        return (vendor, comments)
    }

    /// Changed fields first (so a new DATE is read before an ORIGINALDATE), then everything kept.
    static func apply(_ request: TagWriteRequest, to comments: [String]) -> [String] {
        var removed = Set<String>()
        var added: [String] = []
        func setText(_ keys: [String], _ change: TagWriteRequest.TextChange) {
            guard change != .keep else { return }
            removed.formUnion(keys)
            if case .set(let value) = change { added.append("\(keys[0])=\(value.trimmed)") }
        }
        func setPosition(_ key: String, number: Int?, total: Int?, clearNumber: Bool, clearTotal: Bool, totalKey: String, totalAliases: Set<String>) {
            guard number != nil || total != nil || clearNumber || clearTotal else { return }
            var oldNum: Int?
            var oldInlineTotal: Int?
            var oldSeparateTotal: Int?
            for comment in comments {
                let pair = comment.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.count == 2 else { continue }
                let name = pair[0].uppercased()
                if name == key {
                    let parts = pair[1].split(separator: "/", maxSplits: 1).map(String.init)
                    oldNum = oldNum ?? TagReader.leadingNumber(parts.first)
                    if parts.count > 1 { oldInlineTotal = oldInlineTotal ?? TagReader.leadingNumber(parts[1]) }
                } else if totalAliases.contains(name) {
                    oldSeparateTotal = oldSeparateTotal ?? TagReader.leadingNumber(String(pair[1]))
                }
            }
            let newNum = clearNumber ? nil : (number ?? oldNum)
            let existingTotal = oldInlineTotal ?? oldSeparateTotal
            let newTot: Int?
            if clearTotal {
                newTot = nil
                removed.formUnion(totalAliases)
            } else if let total {
                newTot = total > 0 ? total : nil
                removed.formUnion(totalAliases)
            } else if let number {
                if let existing = existingTotal, existing >= number {
                    newTot = existing
                } else {
                    newTot = nil
                    removed.formUnion(totalAliases)
                }
            } else {
                newTot = existingTotal
            }
            removed.insert(key)
            if let newNum {
                let suffix = (oldInlineTotal != nil || total != nil) && newTot != nil ? "/\(newTot!)" : ""
                added.append("\(key)=\(newNum)\(suffix)")
            }
            if let newTot, (total != nil || newNum == nil) {
                added.append("\(totalKey)=\(newTot)")
            }
        }
        setText(["TITLE"], request.change(request.title, cleared: request.clearTitle))
        setText(["ARTIST"], request.change(request.artist, cleared: request.clearArtist))
        setText(["ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST"], request.change(request.albumArtist, cleared: request.clearAlbumArtist))
        setText(["ALBUM"], request.change(request.album, cleared: request.clearAlbum))
        setText(["COMPOSER"], request.change(request.composer, cleared: request.clearComposer))
        if request.clearYear {
            removed.formUnion(["DATE", "YEAR", "ORIGINALDATE"])
        } else if let date = request.dateValue {
            removed.formUnion(["DATE", "YEAR"])
            added.append("DATE=\(date)")
        }
        if request.clearGenre {
            removed.insert("GENRE")
        } else if let genres = request.genres {
            removed.insert("GENRE")
            added += genres.map { "GENRE=\($0)" }
        }
        setPosition("TRACKNUMBER", number: request.trackNumber, total: request.trackTotal, clearNumber: request.clearTrackNumber, clearTotal: request.clearTrackTotal, totalKey: "TRACKTOTAL", totalAliases: ["TRACKTOTAL", "TOTALTRACKS"])
        setPosition("DISCNUMBER", number: request.discNumber, total: request.discTotal, clearNumber: request.clearDiscNumber, clearTotal: request.clearDiscTotal, totalKey: "DISCTOTAL", totalAliases: ["DISCTOTAL", "TOTALDISCS"])
        if request.clearBpm {
            removed.formUnion(["BPM", "TEMPO"])
        } else if let bpm = request.bpm {
            removed.formUnion(["BPM", "TEMPO"])
            added.append("BPM=\(bpm)")
        }
        if request.clearLyrics {
            removed.formUnion(["LYRICS", "UNSYNCEDLYRICS"])
        } else if let lyrics = request.lyrics, !lyrics.trimmed.isEmpty {
            removed.formUnion(["LYRICS", "UNSYNCEDLYRICS"])
            added.append("LYRICS=\(lyrics)")
        }
        if let compilation = request.isCompilation {
            removed.insert("COMPILATION")
            if compilation { added.append("COMPILATION=1") }
        }
        if let podcast = request.isPodcast {
            removed.insert("PODCAST")
            if podcast { added.append("PODCAST=1") }
        }
        if request.clearRating || request.rating == 0 {
            removed.insert("RATING")
        } else if let stars = request.rating, (1...5).contains(stars) {
            removed.insert("RATING")
            added.append("RATING=\(stars * 20)")
        }
        if request.clearMediaKind {
            removed.formUnion(["MEDIAKIND", "ITUNESMEDIATYPE"])
        } else if let kind = request.mediaKind {
            removed.formUnion(["MEDIAKIND", "ITUNESMEDIATYPE"])
            added.append("MEDIAKIND=\(kind.displayName)")
        }
        if request.clearSeasonNumber {
            removed.insert("TVSEASON")
        } else if let season = request.seasonNumber {
            removed.insert("TVSEASON")
            added.append("TVSEASON=\(season)")
        }
        if request.clearEpisodeNumber {
            removed.insert("TVEPISODE")
        } else if let episode = request.episodeNumber {
            removed.insert("TVEPISODE")
            added.append("TVEPISODE=\(episode)")
        }

        setText(["COMMENT"], request.extendedChange(.comment))
        setText(["ORIGINALARTIST", "ORIGARTIST"], request.extendedChange(.originalArtist))
        setText(["COPYRIGHT"], request.extendedChange(.copyright))
        setText(["URL", "WEBSITE"], request.extendedChange(.url))
        setText(["ENCODEDBY", "ENCODED-BY"], request.extendedChange(.encodedBy))
        setText(["MOOD"], request.extendedChange(.mood))
        setText(["CONDUCTOR"], request.extendedChange(.conductor))
        setText(["LYRICIST"], request.extendedChange(.lyricist))
        setText(["ORIGINALLYRICIST"], request.extendedChange(.originalLyricist))
        setText(["LABEL", "ORGANIZATION"], request.extendedChange(.label))
        setText(["REMIXER", "REMIXEDBY"], request.extendedChange(.remixedBy))
        setText(["RADIOSTATIONNAME"], request.extendedChange(.radioStationName))
        setText(["ISRC"], request.extendedChange(.isrc))
        setText(["CATALOGNUMBER"], request.extendedChange(.catalogNumber))
        setText(["INITIALKEY"], request.extendedChange(.initialKey))
        setText(["WWWAUDIOFILE"], request.extendedChange(.audioFileWebpage))
        setText(["WWWARTIST"], request.extendedChange(.artistWebpage))
        setText(["WWWAUDIOSOURCE"], request.extendedChange(.audioSourceWebpage))
        setText(["WWWRADIOSTATION"], request.extendedChange(.radioStationWebpage))
        setText(["WWWCOMMERCIALINFO"], request.extendedChange(.buyCDWebpage))
        setText(["GROUPING"], request.extendedChange(.grouping))
        setText(["SUBTITLE"], request.extendedChange(.subtitle))
        setText(["RELEASETIME"], request.extendedChange(.releaseTime))
        setText(["PODCASTCATEGORY"], request.extendedChange(.podcastCategory))
        setText(["PODCASTDESC", "PODCASTDESCRIPTION"], request.extendedChange(.podcastDescription))
        setText(["PODCASTID"], request.extendedChange(.podcastId))
        setText(["PODCASTURL"], request.extendedChange(.podcastUrl))
        setText(["TVSHOW"], request.extendedChange(.showTitle))
        setText(["TVEPISODEID"], request.extendedChange(.episodeId))
        setText(["TITLESORT"], request.extendedChange(.sortTitle))
        setText(["ARTISTSORT"], request.extendedChange(.sortArtist))
        setText(["ALBUMARTISTSORT"], request.extendedChange(.sortAlbumArtist))
        setText(["ALBUMSORT"], request.extendedChange(.sortAlbum))
        setText(["COMPOSERSORT"], request.extendedChange(.sortComposer))
        setText(["SHOWSORT"], request.extendedChange(.sortShow))
        if request.clearArtwork || request.artwork != nil { removed.insert("METADATA_BLOCK_PICTURE") }
        let kept = comments.filter { comment in
            let key = comment.split(separator: "=", maxSplits: 1).first.map { $0.uppercased() } ?? ""
            return !removed.contains(key)
        }
        return added + kept
    }

    static func commentsBlock(vendor: String, _ comments: [String]) -> Data {
        var data = Data.le32(vendor.utf8.count) + Data(vendor.utf8) + Data.le32(comments.count)
        for comment in comments { data += Data.le32(comment.utf8.count) + Data(comment.utf8) }
        return data
    }

    static func pictureBlock(_ image: Data) -> Data {
        let mime = Data(ArtworkEncoder.mimeType(image).utf8)
        let size = ArtworkEncoder.pixelSize(image)
        return Data.be32(3) + Data.be32(mime.count) + mime + Data.be32(0)
            + Data.be32(size.width) + Data.be32(size.height) + Data.be32(24) + Data.be32(0)
            + Data.be32(image.count) + image
    }
}

// MARK: - WAV

/// Rewrites a WAV's metadata: an embedded "id3 " chunk (ID3v2.4, with artwork) plus a matching
/// LIST/INFO chunk for players that only read INFO. Audio and every other chunk are copied as is.
enum RIFFWriter {
    static func rewrite(_ source: ByteSource, _ request: TagWriteRequest, into output: FileHandle) throws {
        let head = source.read(12, at: 0)
        guard head.ascii(0, 4) == "RIFF", head.ascii(8, 4) == "WAVE" else {
            throw TagWriteError.unsupportedFormat("wav (not a RIFF/WAVE file)")
        }
        // The current tags (id3 first, INFO as fallback) are the base the request is applied to.
        var frames: [ID3Writer.Frame] = []
        var offset: UInt64 = 12
        var kept: [(offset: UInt64, length: UInt64)] = []
        while offset + 8 <= source.size {
            let header = source.read(8, at: offset)
            let id = header.ascii(0, 4)
            let size = UInt64(header.uint32LE(4))
            let body = offset + 8
            let padded = size + (size % 2)
            let end = min(body + padded, source.size)
            if id.lowercased() == "id3 " {
                frames = try existingFrames(source, body: body, size: size)
            } else if id == "LIST", source.read(4, at: body).ascii(0, 4) == "INFO" {
                // Replaced below.
            } else {
                kept.append((offset, end - offset))
            }
            offset = body + padded
        }
        let base = RIFFTags.read(source).tags
        if frames.isEmpty { frames = seed(from: base) }
        frames = ID3Writer.apply(request, to: frames)
        let id3Body = ID3Writer.tag(frames)
        let info = infoChunk(applying: request, to: base)

        try output.write(contentsOf: Data("RIFF".utf8) + Data.le32(0) + Data("WAVE".utf8))
        var total = 4
        for chunk in kept {
            try TagWriter.copyRest(source, from: chunk.offset, to: chunk.offset + chunk.length, into: output)
            total += Int(chunk.length)
        }
        var tail = Data()
        tail.append(chunk("id3 ", id3Body))
        if !info.isEmpty { tail.append(chunk("LIST", Data("INFO".utf8) + info)) }
        try output.write(contentsOf: tail)
        total += tail.count
        try output.seek(toOffset: 4)
        try output.write(contentsOf: Data.le32(total))
    }

    private static func chunk(_ id: String, _ body: Data) -> Data {
        var data = Data(id.utf8) + Data.le32(body.count) + body
        if body.count % 2 == 1 { data.append(0) }
        return data
    }

    static func existingFrames(_ source: ByteSource, body: UInt64, size: UInt64) throws -> [ID3Writer.Frame] {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        let out = try FileHandle(forWritingTo: temp)
        try TagWriter.copyRest(source, from: body, to: min(body + size, source.size), into: out)
        try out.close()
        let input = try FileHandle(forReadingFrom: temp)
        defer { try? input.close() }
        return try ID3Writer.readFrames(ByteSource(file: input)).frames
    }

    private static func seed(from tags: FileTags) -> [ID3Writer.Frame] {
        var request = TagWriteRequest()
        request.title = tags.title
        request.artist = tags.artist
        request.album = tags.album
        request.year = tags.year
        request.genre = tags.genres.isEmpty ? nil : tags.genres.joined(separator: "; ")
        request.trackNumber = tags.trackNumber
        for key in [ExtendedTagKey.comment, .copyright, .encodedBy, .label, .isrc] {
            if let value = tags.extended[key] { request.extended[key] = value }
        }
        return request.hasChanges ? ID3Writer.apply(request, to: []) : []
    }

    private static func infoChunk(applying request: TagWriteRequest, to tags: FileTags) -> Data {
        func text(_ change: TagWriteRequest.TextChange, _ current: String?) -> String? {
            switch change {
            case .keep: return current
            case .remove: return nil
            case .set(let value): return value.trimmed
            }
        }
        var fields: [(String, String?)] = [
            ("INAM", text(request.change(request.title, cleared: request.clearTitle), tags.title)),
            ("IART", text(request.change(request.artist, cleared: request.clearArtist), tags.artist)),
            ("IPRD", text(request.change(request.album, cleared: request.clearAlbum), tags.album)),
        ]
        let date = request.clearYear ? nil : (request.dateValue ?? tags.dateText ?? tags.year.map(String.init))
        fields.append(("ICRD", date))
        let genres = request.clearGenre ? nil : (request.genres ?? (tags.genres.isEmpty ? nil : tags.genres))
        fields.append(("IGNR", genres?.joined(separator: "; ")))
        fields.append(("ITRK", request.clearTrackNumber ? nil : (request.trackNumber ?? tags.trackNumber).map(String.init)))
        fields.append(("ICMT", text(request.extendedChange(.comment), tags.extended[.comment])))
        fields.append(("ICOP", text(request.extendedChange(.copyright), tags.extended[.copyright])))
        fields.append(("IENG", text(request.extendedChange(.encodedBy), tags.extended[.encodedBy])))
        fields.append(("IPUB", text(request.extendedChange(.label), tags.extended[.label])))
        fields.append(("ISRC", text(request.extendedChange(.isrc), tags.extended[.isrc])))
        var data = Data()
        for (id, value) in fields {
            guard let value, !value.isEmpty else { continue }
            data.append(chunk(id, Data(value.utf8) + Data([0])))
        }
        return data
    }
}

// MARK: - AIFF

/// Rewrites an AIFF/AIFC file's metadata as an embedded "ID3 " chunk (ID3v2.4, with artwork).
/// Audio ("COMM", "SSND") and every other chunk are copied byte for byte.
enum AIFFWriter {
    static func rewrite(_ source: ByteSource, _ request: TagWriteRequest, into output: FileHandle) throws {
        let head = source.read(12, at: 0)
        let formType = head.ascii(8, 4)
        guard head.ascii(0, 4) == "FORM", formType == "AIFF" || formType == "AIFC" else {
            throw TagWriteError.unsupportedFormat("aif (not a FORM/AIFF file)")
        }
        var frames: [ID3Writer.Frame] = []
        var offset: UInt64 = 12
        var kept: [(offset: UInt64, length: UInt64, needsPad: Bool)] = []
        while offset + 8 <= source.size {
            let header = source.read(8, at: offset)
            let id = header.ascii(0, 4)
            let size = UInt64(header.uint32BE(4))
            let body = offset + 8
            let padded = size + (size % 2)
            let unpaddedEnd = min(body + size, source.size)
            let end = min(body + padded, source.size)
            if id.uppercased() == "ID3 " {
                frames = try RIFFWriter.existingFrames(source, body: body, size: size)
            } else {
                let length = end - offset
                let needsPad = size % 2 == 1 && end == unpaddedEnd && length % 2 == 1
                kept.append((offset, length, needsPad))
            }
            offset = body + padded
        }
        frames = ID3Writer.apply(request, to: frames)
        let id3Body = ID3Writer.tag(frames)

        try output.write(contentsOf: Data("FORM".utf8) + Data.be32(0) + Data(formType.utf8))
        var total: UInt64 = 4
        for chunk in kept {
            try TagWriter.copyRest(source, from: chunk.offset, to: chunk.offset + chunk.length, into: output)
            total += chunk.length
            if chunk.needsPad {
                try output.write(contentsOf: Data([0]))
                total += 1
            }
        }
        let id3Chunk = chunk("ID3 ", id3Body)
        try output.write(contentsOf: id3Chunk)
        total += UInt64(id3Chunk.count)
        guard total <= UInt64(UInt32.max) else {
            throw TagWriteError.io("the file is larger than 4 GB (AIFF limit)")
        }
        try output.seek(toOffset: 4)
        try output.write(contentsOf: Data.be32(Int(total)))
    }

    private static func chunk(_ id: String, _ body: Data) -> Data {
        var data = Data(id.utf8) + Data.be32(body.count) + body
        if body.count % 2 == 1 { data.append(0) }
        return data
    }
}
