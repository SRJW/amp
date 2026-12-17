import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Amp
import XCTest

final class TagWriterTests: XCTestCase {
    private let audio = Data((0..<256).map { UInt8($0) })

    /// A real 64 × 48 PNG, so the artwork is decoded and re-encoded like a real cover.
    private func png() -> Data {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0.8, green: 0.2, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return out as Data
    }

    func testMp3EditsOnlyWhatWasAskedAndKeepsTheAudio() throws {
        for v4 in [false, true] {
            let url = TagFixtures.write(TagFixtures.mp3(v4: v4) + audio, name: "song.mp3")
            var request = TagWriteRequest()
            request.title = "Earfquake"
            request.clearArtist = true
            request.releaseDate = "2019-05"
            request.genre = "Hip Hop; Neo Soul"
            request.bpm = 80
            request.trackNumber = 5
            try TagWriter.write(request, to: url)

            let tags = TagReader.read(url)
            XCTAssertEqual(tags.title, "Earfquake")
            XCTAssertNil(tags.artist)
            XCTAssertEqual(tags.dateText, "2019-05")
            XCTAssertEqual(tags.year, 2019)
            XCTAssertEqual(tags.genres, ["Hip Hop", "Neo Soul"])
            XCTAssertEqual(usableBpm(tags.bpmText), 80)
            XCTAssertEqual(tags.trackNumber, 5)
            // Untouched frames stay.
            XCTAssertEqual(tags.albumArtist, "Tyler, The Creator")
            XCTAssertEqual(tags.album, "IGOR")
            XCTAssertEqual(tags.discNumber, 1)
            XCTAssertEqual(tags.lyrics, "la la la")
            XCTAssertEqual(TagReader.artwork(url), TagFixtures.jpeg)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(data.suffix(audio.count), audio)
            XCTAssertEqual(data.byte(3), 4) // now ID3v2.4
        }
    }

    func testMp3TrackNumberKeepsTheTotal() throws {
        let url = TagFixtures.write(TagFixtures.mp3(v4: true) + audio, name: "song.mp3")
        var request = TagWriteRequest()
        request.trackNumber = 7
        try TagWriter.write(request, to: url)
        let header = try Data(contentsOf: url)
        XCTAssertNotNil(header.range(of: Data("7/12".utf8)))
    }

    func testTrackAndDiscRepairsRoundTripInEveryWritableFormat() throws {
        let fixtures: [(String, Data)] = [("mp3", TagFixtures.mp3(v4: true) + audio),
                                          ("m4a", TagFixtures.m4a()), ("flac", TagFixtures.flac() + audio)]
        for (ext, data) in fixtures {
            let url = TagFixtures.write(data, name: "ordering.\(ext)")
            let before = TagReader.read(url)
            var request = TagWriteRequest()
            request.trackNumber = 7
            request.discNumber = 2
            try TagWriter.write(request, to: url)
            let after = TagReader.read(url)
            XCTAssertEqual(after.trackNumber, 7, ext)
            XCTAssertEqual(after.discNumber, 2, ext)
            XCTAssertEqual(after.title, before.title, ext)
            XCTAssertEqual(after.artist, before.artist, ext)
            XCTAssertEqual(after.album, before.album, ext)
            if ext != "m4a" { XCTAssertEqual(try Data(contentsOf: url).suffix(audio.count), audio, ext) }
        }
    }

    func testFlacPositionRepairsKeepValidTotalsAndRemoveImpossibleTotals() {
        var request = TagWriteRequest()
        request.trackNumber = 7
        request.discNumber = 2
        let comments = FLACWriter.apply(request, to: ["TRACKNUMBER=1/12", "DISCNUMBER=1/1", "TRACKTOTAL=12", "DISCTOTAL=1", "TITLE=Song"])
        XCTAssertTrue(comments.contains("TRACKNUMBER=7/12"))
        XCTAssertTrue(comments.contains("TRACKTOTAL=12"))
        XCTAssertTrue(comments.contains("DISCNUMBER=2"))
        XCTAssertFalse(comments.contains("DISCTOTAL=1"))
        XCTAssertTrue(comments.contains("TITLE=Song"))
    }

    func testMp3ArtworkIsScaledToJpegAndCanBeRemoved() throws {
        let url = TagFixtures.write(TagFixtures.mp3(v4: true) + audio, name: "song.mp3")
        var request = TagWriteRequest()
        request.artwork = png()
        try TagWriter.write(request, to: url)
        let art = try XCTUnwrap(TagReader.artwork(url))
        XCTAssertEqual(Array(art.prefix(2)), [0xFF, 0xD8])

        var clear = TagWriteRequest()
        clear.clearArtwork = true
        try TagWriter.write(clear, to: url)
        XCTAssertFalse(TagReader.read(url).hasArtwork)
        XCTAssertEqual(try Data(contentsOf: url).suffix(audio.count), audio)
    }

    func testMp3WithOnlyAnId3v1TagKeepsItsValues() throws {
        var v1 = Data("TAG".utf8)
        func field(_ text: String, _ length: Int) -> Data { Data(text.utf8) + Data(repeating: 0, count: length - text.utf8.count) }
        v1 += field("Old Title", 30) + field("Old Artist", 30) + field("Old Album", 30) + field("1999", 4)
        v1 += Data(repeating: 0, count: 28) + Data([0, 3, 17])
        let url = TagFixtures.write(audio + v1, name: "old.mp3")
        var request = TagWriteRequest()
        request.title = "New Title"
        try TagWriter.write(request, to: url)
        let tags = TagReader.read(url)
        XCTAssertEqual(tags.title, "New Title")
        XCTAssertEqual(tags.artist, "Old Artist")
        XCTAssertEqual(tags.album, "Old Album")
        XCTAssertEqual(tags.year, 1999)
        XCTAssertEqual(tags.trackNumber, 3)
        XCTAssertEqual(try Data(contentsOf: url).suffix(audio.count), audio) // the v1 tag is gone, the audio isn't
    }

    func testM4aEdits() throws {
        let url = TagFixtures.write(TagFixtures.m4a(), name: "song.m4a")
        var request = TagWriteRequest()
        request.title = "Rich Flex (Clean)"
        request.genre = "Hip Hop; Trap"
        request.bpm = 153
        request.trackNumber = 2
        request.clearYear = true
        try TagWriter.write(request, to: url)
        let tags = TagReader.read(url)
        XCTAssertEqual(tags.title, "Rich Flex (Clean)")
        XCTAssertEqual(tags.genres, ["Hip Hop", "Trap"])
        XCTAssertEqual(tags.bpmText, "153")
        XCTAssertEqual(tags.trackNumber, 2)
        XCTAssertNil(tags.year)
        XCTAssertEqual(tags.artist, "Drake/21 Savage")
        XCTAssertTrue(tags.isCompilation)
        XCTAssertEqual(TagReader.artwork(url), TagFixtures.jpeg)
        // The total of 16 tracks is kept.
        let data = try Data(contentsOf: url)
        XCTAssertNotNil(data.range(of: Data([0, 0, 0, 2, 0, 16, 0, 0])))
    }

    func testM4aChunkOffsetsFollowTheMediaData() throws {
        typealias F = TagFixtures
        let samples = Data("SAMPLES!".utf8)
        func file(stco offset: Int) -> Data {
            let stco = F.atom("stco", Data([0, 0, 0, 0]) + F.be32(1) + F.be32(offset))
            let trak = F.atom("trak", F.atom("mdia", F.atom("minf", F.atom("stbl", stco))))
            let ftyp = F.atom("ftyp", Data("M4A ".utf8) + F.be32(0))
            return ftyp + F.atom("moov", trak) + F.atom("mdat", samples)
        }
        // The chunk offset points at the samples inside mdat.
        let draft = file(stco: 0)
        let original = file(stco: draft.count - samples.count)
        let url = F.write(original, name: "song.m4a")
        var request = TagWriteRequest()
        request.title = "A title long enough to grow the moov box"
        try TagWriter.write(request, to: url)

        let data = try Data(contentsOf: url)
        let stco = try XCTUnwrap(data.range(of: Data("stco".utf8)))
        let offset = Int(data.uint32BE(stco.upperBound + 8))
        XCTAssertEqual(data.slice(offset, samples.count), samples)
        XCTAssertEqual(TagReader.read(url).title, "A title long enough to grow the moov box")
    }

    func testFlacEditsKeepStreamInfoAndAudio() throws {
        let url = TagFixtures.write(TagFixtures.flac() + audio, name: "song.flac")
        var request = TagWriteRequest()
        request.artist = "Offset & Metro Boomin"
        request.releaseDate = "2017-10-31"
        request.clearGenre = true
        request.artwork = png()
        try TagWriter.write(request, to: url)
        let tags = TagReader.read(url)
        XCTAssertEqual(tags.artist, "Offset & Metro Boomin")
        XCTAssertEqual(tags.title, "Nightmare")
        XCTAssertEqual(tags.dateText, "2017-10-31")
        XCTAssertEqual(tags.genres, [])
        XCTAssertEqual(tags.lyrics, "words")
        XCTAssertEqual(Array(try XCTUnwrap(TagReader.artwork(url)).prefix(2)), [0xFF, 0xD8])
        let source = ByteSource(file: try FileHandle(forReadingFrom: url))
        let info = FLACTags.read(source)
        XCTAssertEqual(info.sampleRate, 44_100)
        XCTAssertEqual(info.totalSamples, 441_000)
        XCTAssertEqual(try Data(contentsOf: url).suffix(audio.count), audio)
    }

    func testUnsupportedFormatsAndEmptyRequestsAreRefused() {
        let url = TagFixtures.write(Data("RIFF".utf8) + Data(repeating: 0, count: 40), name: "song.wav")
        var request = TagWriteRequest()
        request.title = "x"
        XCTAssertThrowsError(try TagWriter.write(request, to: url)) { error in
            XCTAssertEqual(error as? TagWriteError, .unsupportedFormat("wav (not a RIFF/WAVE file)"))
        }
        XCTAssertThrowsError(try TagWriter.write(TagWriteRequest(), to: url)) { error in
            XCTAssertEqual(error as? TagWriteError, .nothingToWrite)
        }
    }

    func testRequestChanges() {
        var request = TagWriteRequest()
        XCTAssertFalse(request.hasChanges)
        request.title = "  "
        XCTAssertEqual(request.change(request.title, cleared: false), .remove) // blank removes
        XCTAssertEqual(request.change(nil, cleared: false), .keep)
        request.year = 2001
        XCTAssertEqual(request.dateValue, "2001")
        request.releaseDate = "2001-09"
        XCTAssertEqual(request.dateValue, "2001-09")
        request.genre = "Rock; ; Pop"
        XCTAssertEqual(request.genres, ["Rock", "Pop"])
    }

    func testMP4ExtendedBoxBodyAndChunkOffsetThreshold() throws {
        let payload = Data([1, 2, 3, 4])
        let extendedBox = Data.be32(1) + Data("udta".utf8) + Data.be64(UInt64(16 + payload.count)) + payload
        XCTAssertEqual(MP4Writer.body(extendedBox), payload)

        // Two chunk offsets: one before moov (100), one after moov (1000).
        let stcoBody = Data.be32(0) + Data.be32(2) + Data.be32(100) + Data.be32(1000)
        let stbl = MP4Writer.box("stbl", MP4Writer.box("stco", stcoBody))
        let moov = MP4Writer.box("trak", MP4Writer.box("mdia", MP4Writer.box("minf", stbl)))
        let shifted = try MP4Writer.shiftChunkOffsets(moov, after: 500, by: 250)
        var container = shifted
        var stco = Data()
        for type in ["trak", "mdia", "minf", "stbl", "stco"] {
            stco = try XCTUnwrap(MP4Writer.children(container).first { $0.type == type }).box
            container = MP4Writer.body(stco)
        }
        XCTAssertEqual(stco.uint32BE(16), 100, "Chunks before moov must stay untouched")
        XCTAssertEqual(stco.uint32BE(20), 1250, "Chunks after moov must shift by delta")
    }

    func testEmbeddingLineByLineLyricsRoundTripsInMp3M4aFlacAndAiff() throws {
        let lrc = LyricsFormatter.lineByLineLRC(from: "[00:05.00]<00:05.00>First <00:05.40>line\n[00:12.50]Second line", offsetMs: 250)
        XCTAssertEqual(lrc, "[00:05.25]First line\n[00:12.75]Second line")
        let fixtures: [(String, Data)] = [
            ("mp3", TagFixtures.mp3(v4: true) + audio),
            ("m4a", TagFixtures.m4a()),
            ("flac", TagFixtures.flac() + audio),
            ("aif", TagFixtures.aiff(withID3: true, audio: audio)),
        ]
        for (ext, data) in fixtures {
            let url = TagFixtures.write(data, name: "lyrics-embed.\(ext)")
            try TagWriter.write(TagWriteRequest(lyrics: lrc), to: url)
            let readBack = TagReader.read(url).lyrics
            XCTAssertEqual(readBack, lrc, ext)
            guard case .synced(let lines) = LyricsParser.parse(readBack) else {
                XCTFail("Expected synced lyrics after embedding in \(ext)")
                continue
            }
            XCTAssertEqual(lines.map(\.text), ["First line", "Second line"], ext)
            XCTAssertEqual(lines.map(\.timeMs), [5_250, 12_750], ext)
        }
    }

    func testAiffAndAifcCreateUpdateAndClearTagsAndArtworkKeepingAudio() throws {
        let cases: [(ext: String, formType: String, existingV4: Bool?)] = [
            ("aif", "AIFF", nil),
            ("aiff", "AIFF", false),
            ("aifc", "AIFC", true),
        ]
        for entry in cases {
            let url = TagFixtures.write(
                TagFixtures.aiff(formType: entry.formType, withID3: entry.existingV4, oddChunk: Data("odd".utf8), audio: audio),
                name: "song.\(entry.ext)"
            )
            var request = TagWriteRequest()
            request.title = "Closer"
            request.artist = "The Chainsmokers"
            request.album = "Collage"
            request.year = 2016
            request.genre = "House; Pop"
            request.bpm = 125
            request.trackNumber = 1
            request.discNumber = 1
            request.artwork = png()
            try TagWriter.write(request, to: url)

            let tags = TagReader.read(url)
            XCTAssertEqual(tags.title, "Closer", entry.ext)
            XCTAssertEqual(tags.artist, "The Chainsmokers", entry.ext)
            XCTAssertEqual(tags.album, "Collage", entry.ext)
            XCTAssertEqual(tags.year, 2016, entry.ext)
            XCTAssertEqual(tags.genres, ["House", "Pop"], entry.ext)
            XCTAssertEqual(usableBpm(tags.bpmText), 125, entry.ext)
            XCTAssertEqual(tags.trackNumber, 1, entry.ext)
            XCTAssertEqual(tags.discNumber, 1, entry.ext)
            let art = try XCTUnwrap(TagReader.artwork(url), entry.ext)
            XCTAssertEqual(Array(art.prefix(2)), [0xFF, 0xD8], entry.ext)

            let fileData = try Data(contentsOf: url)
            XCTAssertEqual(fileData.ascii(0, 4), "FORM", entry.ext)
            XCTAssertEqual(fileData.ascii(8, 4), entry.formType, entry.ext)
            XCTAssertEqual(Int(fileData.uint32BE(4)), fileData.count - 8, entry.ext)
            XCTAssertNotNil(fileData.range(of: audio), entry.ext)
            XCTAssertNotNil(fileData.range(of: Data("ANNO".utf8)), entry.ext)

            var clear = TagWriteRequest()
            clear.clearArtwork = true
            clear.clearGenre = true
            try TagWriter.write(clear, to: url)
            let cleared = TagReader.read(url)
            XCTAssertFalse(cleared.hasArtwork, entry.ext)
            XCTAssertEqual(cleared.genres, [], entry.ext)
            XCTAssertEqual(cleared.title, "Closer", entry.ext)
            XCTAssertNotNil(try Data(contentsOf: url).range(of: audio), entry.ext)
        }
    }

    func testAiffMissingTrailingPadByteIsRestoredBeforeId3Chunk() throws {
        // Construct a minimal FORM/AIFF ending with an odd-sized ANNO chunk missing its trailing 0x00 pad byte.
        let comm = Data("COMM".utf8) + Data.be32(18) + Data(repeating: 0, count: 18)
        let ssndBody = Data(repeating: 0, count: 8) + audio
        let ssnd = Data("SSND".utf8) + Data.be32(ssndBody.count) + ssndBody
        let oddAnno = Data("ANNO".utf8) + Data.be32(3) + Data("abc".utf8) // missing pad byte
        let body = Data("AIFF".utf8) + comm + ssnd + oddAnno
        let raw = Data("FORM".utf8) + Data.be32(body.count) + body
        let url = TagFixtures.write(raw, name: "unpadded.aif")

        var request = TagWriteRequest()
        request.title = "Padded OK"
        try TagWriter.write(request, to: url)

        XCTAssertEqual(TagReader.read(url).title, "Padded OK")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Int(data.uint32BE(4)), data.count - 8)
        XCTAssertNotNil(data.range(of: audio))
    }

    func testExtendedAudioShellTagsRoundTripAndClearAcrossFormats() throws {
        func minimalWav() -> Data {
            let fmt = Data("fmt ".utf8) + Data.le32(16) + Data(repeating: 0, count: 16)
            let dataChunk = Data("data".utf8) + Data.le32(audio.count) + audio
            let body = Data("WAVE".utf8) + fmt + dataChunk
            return Data("RIFF".utf8) + Data.le32(body.count) + body
        }

        let fixtures: [(String, Data)] = [
            ("mp3", TagFixtures.mp3(v4: true) + audio),
            ("m4a", TagFixtures.m4a()),
            ("flac", TagFixtures.flac() + audio),
            ("wav", minimalWav()),
            ("aif", TagFixtures.aiff(withID3: true, audio: audio)),
        ]

        for (ext, data) in fixtures {
            let url = TagFixtures.write(data, name: "extended.\(ext)")
            var request = TagWriteRequest()
            request.albumArtist = "Various Artists"
            request.composer = "Hans Zimmer"
            request.trackNumber = 3
            request.trackTotal = 14
            request.discNumber = 2
            request.discTotal = 3
            request.rating = 5
            request.isCompilation = true
            request.isPodcast = true
            request.mediaKind = .tvShow
            request.seasonNumber = 4
            request.episodeNumber = 12
            request.lyrics = "[00:01.00]Hello"
            for key in ExtendedTagKey.allCases {
                request.extended[key] = "val-\(key.rawValue)"
            }
            try TagWriter.write(request, to: url)

            let tags = TagReader.read(url)
            XCTAssertEqual(tags.albumArtist, "Various Artists", ext)
            XCTAssertEqual(tags.composer, "Hans Zimmer", ext)
            XCTAssertEqual(tags.trackNumber, 3, ext)
            XCTAssertEqual(tags.trackTotal, 14, ext)
            XCTAssertEqual(tags.discNumber, 2, ext)
            XCTAssertEqual(tags.discTotal, 3, ext)
            XCTAssertEqual(tags.rating, 5, ext)
            XCTAssertTrue(tags.isCompilation, ext)
            XCTAssertTrue(tags.isPodcast, ext)
            XCTAssertEqual(tags.mediaKind, .tvShow, ext)
            XCTAssertEqual(tags.seasonNumber, 4, ext)
            XCTAssertEqual(tags.episodeNumber, 12, ext)
            XCTAssertEqual(tags.lyrics, "[00:01.00]Hello", ext)
            for key in ExtendedTagKey.allCases {
                XCTAssertEqual(tags.extended[key], "val-\(key.rawValue)", "\(ext) \(key.rawValue)")
            }

            var clear = TagWriteRequest()
            clear.clearAlbumArtist = true
            clear.clearComposer = true
            clear.clearTrackTotal = true
            clear.clearDiscTotal = true
            clear.clearLyrics = true
            clear.clearRating = true
            clear.isCompilation = false
            clear.isPodcast = false
            clear.clearMediaKind = true
            clear.clearSeasonNumber = true
            clear.clearEpisodeNumber = true
            for key in ExtendedTagKey.allCases {
                clear.extended[key] = ""
            }
            try TagWriter.write(clear, to: url)

            let cleared = TagReader.read(url)
            XCTAssertNil(cleared.albumArtist, ext)
            XCTAssertNil(cleared.composer, ext)
            XCTAssertEqual(cleared.trackNumber, 3, ext)
            XCTAssertNil(cleared.trackTotal, ext)
            XCTAssertEqual(cleared.discNumber, 2, ext)
            XCTAssertNil(cleared.discTotal, ext)
            XCTAssertNil(cleared.lyrics, ext)
            XCTAssertNil(cleared.rating, ext)
            XCTAssertFalse(cleared.isCompilation, ext)
            XCTAssertFalse(cleared.isPodcast, ext)
            XCTAssertNil(cleared.mediaKind, ext)
            XCTAssertNil(cleared.seasonNumber, ext)
            XCTAssertNil(cleared.episodeNumber, ext)
            for key in ExtendedTagKey.allCases {
                XCTAssertNil(cleared.extended[key], "\(ext) cleared \(key.rawValue)")
            }
        }
    }

    func testRemovingLeadingSpacesPreservesLineStructure() {
        let input = "  [00:01.00]Line one\n\t\tLine two\n\n   Line three  "
        let expected = "[00:01.00]Line one\nLine two\n\nLine three  "
        XCTAssertEqual(EditTagsSheet.removingLeadingSpaces(from: input), expected)
    }

    func testClearingTrackDiscAndBpmAcrossEveryWritableFormat() throws {
        func minimalWav() -> Data {
            let fmt = Data("fmt ".utf8) + Data.le32(16) + Data(repeating: 0, count: 16)
            let dataChunk = Data("data".utf8) + Data.le32(audio.count) + audio
            let body = Data("WAVE".utf8) + fmt + dataChunk
            return Data("RIFF".utf8) + Data.le32(body.count) + body
        }

        let fixtures: [(String, Data)] = [
            ("mp3", TagFixtures.mp3(v4: true) + audio),
            ("m4a", TagFixtures.m4a()),
            ("flac", TagFixtures.flac() + audio),
            ("wav", minimalWav()),
            ("aif", TagFixtures.aiff(withID3: true, audio: audio)),
        ]

        for (ext, data) in fixtures {
            let url = TagFixtures.write(data, name: "clear-pos.\(ext)")
            var write = TagWriteRequest()
            write.title = "Keep Me"
            write.trackNumber = 4
            write.trackTotal = 12
            write.discNumber = 2
            write.discTotal = 3
            write.bpm = 124
            try TagWriter.write(write, to: url)

            var clear = TagWriteRequest()
            clear.clearTrackNumber = true
            clear.clearDiscNumber = true
            clear.clearBpm = true
            try TagWriter.write(clear, to: url)

            let after = TagReader.read(url)
            XCTAssertEqual(after.title, "Keep Me", ext)
            XCTAssertNil(after.trackNumber, ext)
            XCTAssertEqual(after.trackTotal, 12, ext)
            XCTAssertNil(after.discNumber, ext)
            XCTAssertEqual(after.discTotal, 3, ext)
            XCTAssertNil(after.bpmText, ext)
        }
    }

    func testMultiTagBuildRequestRespectsCheckboxesMixedTotalsAndClearAll() throws {
        var unchecked = MultiTagEditSheet.Draft()
        unchecked.album = "Changed"
        XCTAssertNil(try MultiTagEditSheet.buildRequest(from: unchecked))

        var partial = MultiTagEditSheet.Draft()
        partial.checked = [.albumArtist, .album, .genre, .mood, .compilation]
        partial.albumArtist = "Daft Punk"
        partial.album = "Random Access Memories"
        partial.genre = "Electronic; Disco"
        partial.mood = "Energetic"
        partial.compilation = .yes
        partial.artist = "Should Stay Ignored"
        let req = try XCTUnwrap(try MultiTagEditSheet.buildRequest(from: partial))
        XCTAssertEqual(req.albumArtist, "Daft Punk")
        XCTAssertEqual(req.album, "Random Access Memories")
        XCTAssertEqual(req.genre, "Electronic; Disco")
        XCTAssertEqual(req.extended[.mood], "Energetic")
        XCTAssertEqual(req.isCompilation, true)
        XCTAssertNil(req.artist)
        XCTAssertFalse(req.clearArtist)

        var mixedTrackWithTotal = MultiTagEditSheet.Draft()
        mixedTrackWithTotal.checked = [.trackNumber]
        mixedTrackWithTotal.trackNumberMixed = true
        mixedTrackWithTotal.trackTotal = "14"
        let totalReq = try XCTUnwrap(try MultiTagEditSheet.buildRequest(from: mixedTrackWithTotal))
        XCTAssertEqual(totalReq.trackTotal, 14)
        XCTAssertFalse(totalReq.clearTrackNumber)

        var clearAll = MultiTagEditSheet.Draft(
            checked: Set(MultiTagEditSheet.Field.allCases),
            compilation: .no,
            removeArtwork: true
        )
        clearAll.trackNumberMixed = false
        clearAll.discNumberMixed = false
        let clearedReq = try XCTUnwrap(try MultiTagEditSheet.buildRequest(from: clearAll))
        XCTAssertTrue(clearedReq.clearTitle)
        XCTAssertTrue(clearedReq.clearArtist)
        XCTAssertTrue(clearedReq.clearAlbumArtist)
        XCTAssertTrue(clearedReq.clearAlbum)
        XCTAssertTrue(clearedReq.clearYear)
        XCTAssertTrue(clearedReq.clearGenre)
        XCTAssertTrue(clearedReq.clearTrackNumber)
        XCTAssertTrue(clearedReq.clearTrackTotal)
        XCTAssertTrue(clearedReq.clearDiscNumber)
        XCTAssertTrue(clearedReq.clearDiscTotal)
        XCTAssertTrue(clearedReq.clearRating)
        XCTAssertTrue(clearedReq.clearBpm)
        XCTAssertEqual(clearedReq.isCompilation, false)
        XCTAssertTrue(clearedReq.clearComposer)
        XCTAssertEqual(clearedReq.extended[.mood], "")
        XCTAssertEqual(clearedReq.extended[.comment], "")
        XCTAssertEqual(clearedReq.extended[.originalArtist], "")
        XCTAssertEqual(clearedReq.extended[.copyright], "")
        XCTAssertEqual(clearedReq.extended[.url], "")
        XCTAssertEqual(clearedReq.extended[.encodedBy], "")
        XCTAssertTrue(clearedReq.clearArtwork)

        var badBpm = MultiTagEditSheet.Draft()
        badBpm.checked = [.bpm]
        badBpm.bpm = "99999"
        XCTAssertThrowsError(try MultiTagEditSheet.buildRequest(from: badBpm))
    }

    @MainActor
    func testAppRouterEditTagsRoutesSingleVsMultiSongSelection() {
        let song1 = Song(id: 1, title: "One", artist: "Artist", album: "Album", durationMs: 120_000, path: "/tmp/one.mp3")
        let song2 = Song(id: 2, title: "Two", artist: "Artist", album: "Album", durationMs: 120_000, path: "/tmp/two.mp3")

        let router = AppRouter()
        router.editTags([])
        XCTAssertNil(router.songForTagEdit)
        XCTAssertNil(router.tagEditBatch)

        router.editTags([song1])
        XCTAssertEqual(router.songForTagEdit?.id, song1.id)
        XCTAssertNil(router.tagEditBatch)

        router.songForTagEdit = nil
        router.editTags([song1, song2])
        XCTAssertNil(router.songForTagEdit)
        XCTAssertEqual(router.tagEditBatch?.songs.map(\.id), [1, 2])
    }
}

