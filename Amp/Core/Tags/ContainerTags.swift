import Foundation

/// iTunes-style metadata in MP4/M4A files: moov › udta › meta › ilst.
enum MP4Tags {
    struct Result {
        var tags = FileTags()
        var artwork: Data?
    }

    static func read(_ source: ByteSource, wantArtwork: Bool = false) -> Result {
        guard let moov = findAtom("moov", in: source, from: 0, to: source.size) else { return Result() }
        guard let udta = findAtom("udta", in: source, from: moov.bodyStart, to: moov.end),
              let meta = findAtom("meta", in: source, from: udta.bodyStart, to: udta.end)
        else { return Result() }
        // "meta" is a full atom: 4 bytes of version and flags before its children.
        guard let ilst = findAtom("ilst", in: source, from: meta.bodyStart + 4, to: meta.end) else { return Result() }
        var result = Result()
        var year: String?
        var offset = ilst.bodyStart
        while offset + 8 <= ilst.end {
            let header = source.read(8, at: offset)
            let size = UInt64(header.uint32BE(0))
            guard size >= 8, offset + size <= ilst.end else { break }
            let name = header.slice(4, 4)
            let key = String(decoding: name.map { $0 == 0xA9 ? UInt8(ascii: "@") : $0 }, as: UTF8.self)
            let isArtwork = key == "covr"
            do {
                // Artwork can be megabytes: only read it when asked for.
                let item = isArtwork && !wantArtwork ? Data() : source.read(Int(size - 8), at: offset + 8)
                switch key {
                case "@nam": result.tags.title = dataString(item)
                case "@ART": result.tags.artist = dataString(item)
                case "aART": result.tags.albumArtist = dataString(item)
                case "@alb": result.tags.album = dataString(item)
                case "@day": year = dataString(item)
                case "@gen": result.tags.genres = Genres.parse(dataString(item))
                case "gnre":
                    if let payload = dataPayload(item), payload.count >= 2 {
                        let index = Int(payload.uint16BE(0)) - 1
                        if index >= 0, index < ID3.genreNames.count { result.tags.genres = [ID3.genreNames[index]] }
                    }
                case "@wrt": result.tags.composer = dataString(item)
                case "@lyr": result.tags.lyrics = dataString(item)
                case "trkn":
                    if let payload = dataPayload(item), payload.count >= 4 {
                        result.tags.trackNumber = Int(payload.uint16BE(2)).nonZero
                        if payload.count >= 6 { result.tags.trackTotal = Int(payload.uint16BE(4)).nonZero }
                    }
                case "disk":
                    if let payload = dataPayload(item), payload.count >= 4 {
                        result.tags.discNumber = Int(payload.uint16BE(2)).nonZero
                        if payload.count >= 6 { result.tags.discTotal = Int(payload.uint16BE(4)).nonZero }
                    }
                case "tmpo": if let payload = dataPayload(item), payload.count >= 2 { result.tags.bpmText = String(payload.uint16BE(0)) }
                case "cpil": if let payload = dataPayload(item), !payload.isEmpty { result.tags.isCompilation = payload.byte(0) != 0 }
                case "@cmt": result.tags.extended[.comment] = result.tags.extended[.comment] ?? dataString(item)
                case "cprt": result.tags.extended[.copyright] = result.tags.extended[.copyright] ?? dataString(item)
                case "@enc": result.tags.extended[.encodedBy] = result.tags.extended[.encodedBy] ?? dataString(item)
                case "@grp": result.tags.extended[.grouping] = result.tags.extended[.grouping] ?? dataString(item)
                case "pcst": if let payload = dataPayload(item), !payload.isEmpty { result.tags.isPodcast = payload.byte(0) != 0 }
                case "catg": result.tags.extended[.podcastCategory] = result.tags.extended[.podcastCategory] ?? dataString(item)
                case "desc": result.tags.extended[.podcastDescription] = result.tags.extended[.podcastDescription] ?? dataString(item)
                case "egid": result.tags.extended[.podcastId] = result.tags.extended[.podcastId] ?? dataString(item)
                case "purl": result.tags.extended[.podcastUrl] = result.tags.extended[.podcastUrl] ?? dataString(item)
                case "stik": if let payload = dataPayload(item), !payload.isEmpty { result.tags.mediaKind = MediaKind(stikCode: payload.byte(0)) }
                case "tvsh": result.tags.extended[.showTitle] = result.tags.extended[.showTitle] ?? dataString(item)
                case "tvsn": if let payload = dataPayload(item) { result.tags.seasonNumber = result.tags.seasonNumber ?? integerPayload(payload) }
                case "tven": result.tags.extended[.episodeId] = result.tags.extended[.episodeId] ?? dataString(item)
                case "tves": if let payload = dataPayload(item) { result.tags.episodeNumber = result.tags.episodeNumber ?? integerPayload(payload) }
                case "sonm": result.tags.extended[.sortTitle] = result.tags.extended[.sortTitle] ?? dataString(item)
                case "soar": result.tags.extended[.sortArtist] = result.tags.extended[.sortArtist] ?? dataString(item)
                case "soaa": result.tags.extended[.sortAlbumArtist] = result.tags.extended[.sortAlbumArtist] ?? dataString(item)
                case "soal": result.tags.extended[.sortAlbum] = result.tags.extended[.sortAlbum] ?? dataString(item)
                case "soco": result.tags.extended[.sortComposer] = result.tags.extended[.sortComposer] ?? dataString(item)
                case "sosn": result.tags.extended[.sortShow] = result.tags.extended[.sortShow] ?? dataString(item)
                case "rate":
                    if result.tags.rating == nil {
                        if let text = dataString(item), let stars = FLACTags.ratingFromScore(text) {
                            result.tags.rating = stars
                        } else if let payload = dataPayload(item), let score = integerPayload(payload) {
                            result.tags.rating = FLACTags.ratingFromScore(String(score))
                        }
                    }
                case "----":
                    if let freeform = freeformItem(item), let value = dataString(item) {
                        switch freeform.name.uppercased() {
                        case "MOOD": result.tags.extended[.mood] = result.tags.extended[.mood] ?? value
                        case "ORIGARTIST", "ORIGINAL ARTIST": result.tags.extended[.originalArtist] = result.tags.extended[.originalArtist] ?? value
                        case "URL": result.tags.extended[.url] = result.tags.extended[.url] ?? value
                        case "CONDUCTOR": result.tags.extended[.conductor] = result.tags.extended[.conductor] ?? value
                        case "LYRICIST": result.tags.extended[.lyricist] = result.tags.extended[.lyricist] ?? value
                        case "ORIGINALLYRICIST", "ORIGINAL LYRICIST": result.tags.extended[.originalLyricist] = result.tags.extended[.originalLyricist] ?? value
                        case "LABEL", "PUBLISHER": result.tags.extended[.label] = result.tags.extended[.label] ?? value
                        case "REMIXEDBY", "REMIXER": result.tags.extended[.remixedBy] = result.tags.extended[.remixedBy] ?? value
                        case "RADIOSTATIONNAME": result.tags.extended[.radioStationName] = result.tags.extended[.radioStationName] ?? value
                        case "ISRC": result.tags.extended[.isrc] = result.tags.extended[.isrc] ?? value
                        case "CATALOGNUMBER": result.tags.extended[.catalogNumber] = result.tags.extended[.catalogNumber] ?? value
                        case "INITIALKEY": result.tags.extended[.initialKey] = result.tags.extended[.initialKey] ?? value
                        case "WWWAUDIOFILE": result.tags.extended[.audioFileWebpage] = result.tags.extended[.audioFileWebpage] ?? value
                        case "WWWARTIST": result.tags.extended[.artistWebpage] = result.tags.extended[.artistWebpage] ?? value
                        case "WWWAUDIOSOURCE": result.tags.extended[.audioSourceWebpage] = result.tags.extended[.audioSourceWebpage] ?? value
                        case "WWWRADIOSTATION": result.tags.extended[.radioStationWebpage] = result.tags.extended[.radioStationWebpage] ?? value
                        case "WWWCOMMERCIALINFO": result.tags.extended[.buyCDWebpage] = result.tags.extended[.buyCDWebpage] ?? value
                        case "SUBTITLE": result.tags.extended[.subtitle] = result.tags.extended[.subtitle] ?? value
                        case "RELEASETIME": result.tags.extended[.releaseTime] = result.tags.extended[.releaseTime] ?? value
                        case "RATING":
                            result.tags.rating = result.tags.rating ?? FLACTags.ratingFromScore(value)
                        default: break
                        }
                    }
                case "covr":
                    result.tags.hasArtwork = true
                    if wantArtwork, result.artwork == nil { result.artwork = dataPayload(item) }
                default: break
                }
            }
            offset += size
        }
        result.tags.year = TagReader.year(year)
        result.tags.dateText = year
        return result
    }

    struct Atom {
        let bodyStart: UInt64
        let end: UInt64
    }

    /// The first child atom called [name] between [from] and [to].
    static func findAtom(_ name: String, in source: ByteSource, from: UInt64, to: UInt64) -> Atom? {
        var offset = from
        while offset + 8 <= to {
            let header = source.read(16, at: offset)
            var size = UInt64(header.uint32BE(0))
            var headerSize: UInt64 = 8
            if size == 1 {
                size = header.uint64BE(8)
                headerSize = 16
            } else if size == 0 {
                size = to - offset
            }
            guard size >= headerSize else { return nil }
            if header.ascii(4, 4) == name {
                return Atom(bodyStart: offset + headerSize, end: min(offset + size, to))
            }
            offset += size
        }
        return nil
    }

    /// The payload of the first "data" atom inside an ilst item (after its type and locale).
    private static func dataPayload(_ item: Data) -> Data? {
        var offset = 0
        while offset + 8 <= item.count {
            let size = Int(item.uint32BE(offset))
            guard size >= 8, offset + size <= item.count else { return nil }
            if item.ascii(offset + 4, 4) == "data" {
                guard size >= 16 else { return nil }
                return item.slice(offset + 16, size - 16)
            }
            offset += size
        }
        return nil
    }

    private static func dataString(_ item: Data) -> String? {
        dataPayload(item).flatMap { String(data: $0, encoding: .utf8) }?.trimmed.nonBlank
    }

    private static func integerPayload(_ payload: Data) -> Int? {
        switch payload.count {
        case 1: Int(payload.byte(0))
        case 2: Int(payload.uint16BE(0))
        case 4...: Int(payload.uint32BE(0))
        default: nil
        }
    }

    /// Extracts (mean, name) from the body of a `----` freeform ilst atom.
    static func freeformItem(_ item: Data) -> (mean: String, name: String)? {
        var offset = 0
        var mean: String?
        var name: String?
        while offset + 8 <= item.count {
            let size = Int(item.uint32BE(offset))
            guard size >= 8, offset + size <= item.count else { break }
            let type = item.ascii(offset + 4, 4)
            if type == "mean", size >= 12 {
                mean = String(data: item.slice(offset + 12, size - 12), encoding: .utf8)?.trimmed
            } else if type == "name", size >= 12 {
                name = String(data: item.slice(offset + 12, size - 12), encoding: .utf8)?.trimmed
            }
            offset += size
        }
        guard let name, !name.isEmpty else { return nil }
        return (mean ?? "", name)
    }
}

/// FLAC: STREAMINFO, Vorbis comments and PICTURE blocks.
enum FLACTags {
    struct Result {
        var tags = FileTags()
        var artwork: Data?
        var sampleRate = 0
        var channels = 0
        var totalSamples: UInt64 = 0
    }

    static func read(_ source: ByteSource, wantArtwork: Bool = false) -> Result {
        var offset: UInt64 = 0
        // FLAC files may start with an ID3v2 tag.
        let head = source.read(10, at: 0)
        if head.ascii(0, 3) == "ID3" { offset = UInt64(ID3.syncsafe(head, 6)) + 10 }
        guard source.read(4, at: offset).ascii(0, 4) == "fLaC" else { return Result() }
        offset += 4
        var result = Result()
        var last = false
        while !last && offset + 4 <= source.size {
            let header = source.read(4, at: offset)
            last = header.byte(0) & 0x80 != 0
            let type = header.byte(0) & 0x7F
            let length = Int(header.uint24BE(1))
            let bodyOffset = offset + 4
            switch type {
            case 0:
                let info = source.read(length, at: bodyOffset)
                if info.count >= 18 {
                    result.sampleRate = Int(info.uint24BE(10) >> 4)
                    result.channels = Int((info.byte(12) >> 1) & 0x07) + 1
                    result.totalSamples = (UInt64(info.byte(13) & 0x0F) << 32) | UInt64(info.uint32BE(14))
                }
            case 4:
                result.tags = vorbisComments(source.read(min(length, TagReader.maxBytes()), at: bodyOffset), into: result.tags)
            case 6:
                result.tags.hasArtwork = true
                if wantArtwork {
                    let picture = source.read(min(length, TagReader.maxBytes()), at: bodyOffset)
                    if let parsed = pictureBlock(picture), result.artwork == nil || parsed.front { result.artwork = parsed.data }
                }
            default: break
            }
            offset = bodyOffset + UInt64(length)
        }
        return result
    }

    /// Vorbis comments (little-endian lengths): vendor, then KEY=value pairs.
    static func vorbisComments(_ data: Data, into initial: FileTags) -> FileTags {
        var tags = initial
        var position = 0
        let vendorLength = Int(data.uint32LE(position))
        position += 4 + vendorLength
        let count = Int(data.uint32LE(position))
        position += 4
        var genres: [String] = []
        var date: String?
        var lyrics: String?
        for _ in 0..<min(count, 10_000) {
            guard position + 4 <= data.count else { break }
            let length = Int(data.uint32LE(position))
            position += 4
            guard length >= 0, position + length <= data.count else { break }
            let comment = String(decoding: data.slice(position, length), as: UTF8.self)
            position += length
            guard let equals = comment.firstIndex(of: "=") else { continue }
            let key = comment[..<equals].uppercased()
            let value = String(comment[comment.index(after: equals)...]).trimmed
            guard !value.isEmpty else { continue }
            switch key {
            case "TITLE": tags.title = tags.title ?? value
            case "ARTIST": tags.artist = tags.artist ?? value
            case "ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST": tags.albumArtist = tags.albumArtist ?? value
            case "ALBUM": tags.album = tags.album ?? value
            case "TRACKNUMBER":
                let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
                tags.trackNumber = tags.trackNumber ?? TagReader.leadingNumber(parts.first)
                if parts.count > 1 { tags.trackTotal = tags.trackTotal ?? TagReader.leadingNumber(parts[1]) }
            case "TRACKTOTAL", "TOTALTRACKS":
                tags.trackTotal = tags.trackTotal ?? TagReader.leadingNumber(value)
            case "DISCNUMBER":
                let parts = value.split(separator: "/", maxSplits: 1).map(String.init)
                tags.discNumber = tags.discNumber ?? TagReader.leadingNumber(parts.first)
                if parts.count > 1 { tags.discTotal = tags.discTotal ?? TagReader.leadingNumber(parts[1]) }
            case "DISCTOTAL", "TOTALDISCS":
                tags.discTotal = tags.discTotal ?? TagReader.leadingNumber(value)
            case "DATE", "YEAR", "ORIGINALDATE": date = date ?? value
            case "GENRE": genres.append(value)
            case "BPM", "TEMPO": tags.bpmText = tags.bpmText ?? value
            case "COMPOSER": tags.composer = tags.composer ?? value
            case "LYRICS", "UNSYNCEDLYRICS": lyrics = lyrics ?? value
            case "COMPILATION": tags.isCompilation = value == "1" || value.lowercased() == "true"
            case "RATING": tags.rating = tags.rating ?? ratingFromScore(value)
            case "PODCAST": tags.isPodcast = value == "1" || value.lowercased() == "true"
            case "MEDIAKIND", "ITUNESMEDIATYPE": tags.mediaKind = tags.mediaKind ?? ID3.mediaKind(from: value)
            case "TVSEASON": tags.seasonNumber = tags.seasonNumber ?? Int(value)
            case "TVEPISODE": tags.episodeNumber = tags.episodeNumber ?? Int(value)
            case "COMMENT": tags.extended[.comment] = tags.extended[.comment] ?? value
            case "ORIGINALARTIST", "ORIGARTIST": tags.extended[.originalArtist] = tags.extended[.originalArtist] ?? value
            case "COPYRIGHT": tags.extended[.copyright] = tags.extended[.copyright] ?? value
            case "URL", "WEBSITE": tags.extended[.url] = tags.extended[.url] ?? value
            case "ENCODEDBY", "ENCODED-BY": tags.extended[.encodedBy] = tags.extended[.encodedBy] ?? value
            case "MOOD": tags.extended[.mood] = tags.extended[.mood] ?? value
            case "CONDUCTOR": tags.extended[.conductor] = tags.extended[.conductor] ?? value
            case "LYRICIST": tags.extended[.lyricist] = tags.extended[.lyricist] ?? value
            case "ORIGINALLYRICIST": tags.extended[.originalLyricist] = tags.extended[.originalLyricist] ?? value
            case "LABEL", "ORGANIZATION": tags.extended[.label] = tags.extended[.label] ?? value
            case "REMIXER", "REMIXEDBY": tags.extended[.remixedBy] = tags.extended[.remixedBy] ?? value
            case "RADIOSTATIONNAME": tags.extended[.radioStationName] = tags.extended[.radioStationName] ?? value
            case "ISRC": tags.extended[.isrc] = tags.extended[.isrc] ?? value
            case "CATALOGNUMBER": tags.extended[.catalogNumber] = tags.extended[.catalogNumber] ?? value
            case "INITIALKEY": tags.extended[.initialKey] = tags.extended[.initialKey] ?? value
            case "WWWAUDIOFILE": tags.extended[.audioFileWebpage] = tags.extended[.audioFileWebpage] ?? value
            case "WWWARTIST": tags.extended[.artistWebpage] = tags.extended[.artistWebpage] ?? value
            case "WWWAUDIOSOURCE": tags.extended[.audioSourceWebpage] = tags.extended[.audioSourceWebpage] ?? value
            case "WWWRADIOSTATION": tags.extended[.radioStationWebpage] = tags.extended[.radioStationWebpage] ?? value
            case "WWWCOMMERCIALINFO": tags.extended[.buyCDWebpage] = tags.extended[.buyCDWebpage] ?? value
            case "GROUPING": tags.extended[.grouping] = tags.extended[.grouping] ?? value
            case "SUBTITLE": tags.extended[.subtitle] = tags.extended[.subtitle] ?? value
            case "RELEASETIME": tags.extended[.releaseTime] = tags.extended[.releaseTime] ?? value
            case "PODCASTCATEGORY": tags.extended[.podcastCategory] = tags.extended[.podcastCategory] ?? value
            case "PODCASTDESC", "PODCASTDESCRIPTION": tags.extended[.podcastDescription] = tags.extended[.podcastDescription] ?? value
            case "PODCASTID": tags.extended[.podcastId] = tags.extended[.podcastId] ?? value
            case "PODCASTURL": tags.extended[.podcastUrl] = tags.extended[.podcastUrl] ?? value
            case "TVSHOW": tags.extended[.showTitle] = tags.extended[.showTitle] ?? value
            case "TVEPISODEID": tags.extended[.episodeId] = tags.extended[.episodeId] ?? value
            case "TITLESORT": tags.extended[.sortTitle] = tags.extended[.sortTitle] ?? value
            case "ARTISTSORT": tags.extended[.sortArtist] = tags.extended[.sortArtist] ?? value
            case "ALBUMARTISTSORT": tags.extended[.sortAlbumArtist] = tags.extended[.sortAlbumArtist] ?? value
            case "ALBUMSORT": tags.extended[.sortAlbum] = tags.extended[.sortAlbum] ?? value
            case "COMPOSERSORT": tags.extended[.sortComposer] = tags.extended[.sortComposer] ?? value
            case "SHOWSORT": tags.extended[.sortShow] = tags.extended[.sortShow] ?? value
            case "METADATA_BLOCK_PICTURE": tags.hasArtwork = true
            default: break
            }
        }
        if !genres.isEmpty { tags.genres = Genres.normalize(genres.flatMap { Genres.parse($0) }.map { Optional($0) }) }
        tags.year = tags.year ?? TagReader.year(date)
        tags.dateText = tags.dateText ?? date
        tags.lyrics = tags.lyrics ?? lyrics
        return tags
    }

    static func ratingFromScore(_ text: String) -> Int? {
        guard let value = Int(text.trimmed), value > 0 else { return nil }
        if value <= 5 { return value }
        return max(1, min(5, Int((Double(min(value, 100)) / 20.0).rounded())))
    }

    /// A FLAC PICTURE block: type, MIME, description, size, then the image.
    static func pictureBlock(_ data: Data) -> (data: Data, front: Bool)? {
        var position = 0
        let type = data.uint32BE(position)
        position += 4
        let mimeLength = Int(data.uint32BE(position))
        position += 4 + mimeLength
        let descriptionLength = Int(data.uint32BE(position))
        position += 4 + descriptionLength + 16
        let length = Int(data.uint32BE(position))
        position += 4
        guard length > 0, position + length <= data.count else { return nil }
        return (data.slice(position, length), type == 3)
    }
}

/// WAV: an "id3 " chunk, else LIST/INFO text.
enum RIFFTags {
    static func read(_ source: ByteSource, wantArtwork: Bool = false) -> ID3.Result {
        let head = source.read(12, at: 0)
        guard head.ascii(0, 4) == "RIFF", head.ascii(8, 4) == "WAVE" else { return ID3.Result() }
        var offset: UInt64 = 12
        var info = FileTags()
        var id3: ID3.Result?
        while offset + 8 <= source.size {
            let header = source.read(8, at: offset)
            let id = header.ascii(0, 4)
            let size = UInt64(header.uint32LE(4))
            let body = offset + 8
            if id.lowercased() == "id3 " {
                id3 = ID3.read(source, at: body, wantArtwork: wantArtwork)
            } else if id == "LIST", source.read(4, at: body).ascii(0, 4) == "INFO" {
                info = infoChunk(source.read(Int(min(size, 1_000_000)) - 4, at: body + 4))
            }
            offset = body + size + (size % 2)
        }
        guard var result = id3 else { return ID3.Result(tags: info, artwork: nil) }
        result.tags.fillMissing(from: info)
        return result
    }

    private static func infoChunk(_ data: Data) -> FileTags {
        var tags = FileTags()
        var position = 0
        while position + 8 <= data.count {
            let id = data.ascii(position, 4)
            let size = Int(data.uint32LE(position + 4))
            let value = String(data: data.slice(position + 8, size).prefix { $0 != 0 }, encoding: .utf8)?.trimmed.nonBlank
            switch id {
            case "INAM": tags.title = value
            case "IART": tags.artist = value
            case "IPRD": tags.album = value
            case "ICRD": tags.year = TagReader.year(value)
            case "IGNR": tags.genres = Genres.parse(value)
            case "ITRK", "IPRT": tags.trackNumber = TagReader.leadingNumber(value)
            case "ICMT": if let value { tags.extended[.comment] = value }
            case "ICOP": if let value { tags.extended[.copyright] = value }
            case "IENG": if let value { tags.extended[.encodedBy] = value }
            case "IPUB": if let value { tags.extended[.label] = value }
            case "ISRC": if let value { tags.extended[.isrc] = value }
            default: break
            }
            position += 8 + size + (size % 2)
        }
        return tags
    }
}

/// AIFF: an "ID3 " chunk.
enum AIFFTags {
    static func read(_ source: ByteSource, wantArtwork: Bool = false) -> ID3.Result {
        let head = source.read(12, at: 0)
        guard head.ascii(0, 4) == "FORM" else { return ID3.Result() }
        var offset: UInt64 = 12
        while offset + 8 <= source.size {
            let header = source.read(8, at: offset)
            let size = UInt64(header.uint32BE(4))
            if header.ascii(0, 4).uppercased() == "ID3 " {
                return ID3.read(source, at: offset + 8, wantArtwork: wantArtwork)
            }
            offset += 8 + size + (size % 2)
        }
        return ID3.Result()
    }
}

extension Int {
    /// nil for 0 (an unset track or disc number).
    var nonZero: Int? { self == 0 ? nil : self }
}
