import SwiftUI

struct AlbumAppleMusicMetadata: Codable, Equatable, Sendable {
    var upc: String
    var albumURLString: String?
    var trackURLsByTitle: [String: String] = [:]
    var releaseDateText: String?
    var copyright: String?
}

/// Resolves real UPC barcodes and Apple Music links (`music.apple.com`) for an album/track,
/// caching matches cleanly and falling back to an Apple Music search URL when offline.
actor AlbumBarcodeLookup {
    static let shared = AlbumBarcodeLookup()

    private let client: HTTPClient = URLSessionHTTPClient()
    private var memoryCache: [String: AlbumAppleMusicMetadata] = [:]
    private var inFlight: [String: Task<AlbumAppleMusicMetadata, Never>] = [:]
    private var diskLoaded = false

    private static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("album-applemusic-v1.json")
    }

    func resolve(album: Album, songTitles: [String]) async -> AlbumAppleMusicMetadata {
        await loadDiskIfNeeded()
        let key = Self.cacheKey(album: album)
        if let cached = memoryCache[key], cached.albumURLString != nil {
            return cached
        }
        if let existing = inFlight[key] {
            return await existing.value
        }

        let task = Task<AlbumAppleMusicMetadata, Never> {
            let resolved = await self.fetchMetadata(album: album, songTitles: songTitles)
            return resolved
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        memoryCache[key] = result
        await saveDisk()
        return result
    }

    nonisolated static func fallbackURL(artist: String, album: String, trackTitle: String?) -> URL? {
        let queryParts = [artist.trimmed, trackTitle?.trimmed ?? "", album.trimmed]
            .filter { !$0.isEmpty && $0.caseInsensitiveCompare(unknownArtist) != .orderedSame && $0.caseInsensitiveCompare(unknownAlbum) != .orderedSame }
        let term = queryParts.joined(separator: " ")
        guard !term.isEmpty else { return URL(string: "https://music.apple.com") }
        return requestURL("https://music.apple.com/search", [("term", term)])
    }

    nonisolated static func fallbackUPC(album: Album) -> String {
        var seed = UInt64(bitPattern: album.id &* 6364136223846793005)
            ^ UInt64(bitPattern: Int64(album.title.hashValue))
            ^ UInt64(bitPattern: Int64(album.artist.hashValue))
        var digits = [0]
        for _ in 0..<10 {
            seed = seed &* 2862933555777941757 &+ 3037000493
            digits.append(Int((seed >> 16) % 10))
        }
        digits.append(UPCABarcodeEncoder.checkDigit(forFirstEleven: digits))
        return digits.map(String.init).joined()
    }

    private static func cacheKey(album: Album) -> String {
        "\(album.id)|\(album.artist.lowercased().trimmed)|\(album.title.lowercased().trimmed)"
    }

    private func loadDiskIfNeeded() async {
        guard !diskLoaded else { return }
        diskLoaded = true
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let decoded = try? JSONDecoder().decode([String: AlbumAppleMusicMetadata].self, from: data) else {
            return
        }
        memoryCache = decoded
    }

    private func saveDisk() async {
        guard let data = try? JSONEncoder().encode(memoryCache) else { return }
        try? data.write(to: Self.cacheURL, options: [.atomic])
    }

    private func fetchMetadata(album: Album, songTitles: [String]) async -> AlbumAppleMusicMetadata {
        let cleanTitle = CollectionDisplayTitle.normalized(album.title).trimmed
        let cleanArtist = album.artist.trimmed
        guard !cleanTitle.isEmpty, cleanTitle.caseInsensitiveCompare(unknownAlbum) != .orderedSame else {
            return AlbumAppleMusicMetadata(upc: Self.fallbackUPC(album: album))
        }

        async let iTunesTask = fetchITunesAlbum(artist: cleanArtist, albumTitle: cleanTitle, songTitles: songTitles)
        async let upcTask = fetchRealUPC(artist: cleanArtist, albumTitle: cleanTitle)

        let itunes = await iTunesTask
        let realUPC = await upcTask

        let upc = realUPC ?? Self.fallbackUPC(album: album)
        return AlbumAppleMusicMetadata(
            upc: upc,
            albumURLString: itunes?.albumURLString,
            trackURLsByTitle: itunes?.trackURLsByTitle ?? [:],
            releaseDateText: itunes?.releaseDateText,
            copyright: itunes?.copyright
        )
    }

    private struct ITunesAlbumPayload {
        var albumURLString: String?
        var trackURLsByTitle: [String: String] = [:]
        var releaseDateText: String?
        var copyright: String?
    }

    private struct ITunesAlbumSearchResponse: Decodable {
        var results: [ITunesAlbumItem] = []
    }

    private struct ITunesAlbumItem: Decodable {
        var collectionId: Int64?
        var collectionName: String?
        var artistName: String?
        var collectionViewUrl: String?
        var copyright: String?
        var releaseDate: String?
    }

    private func fetchITunesAlbum(artist: String, albumTitle: String, songTitles: [String]) async -> ITunesAlbumPayload? {
        let validArtist = (artist.isEmpty || artist.caseInsensitiveCompare(unknownArtist) == .orderedSame) ? "" : artist
        let term = [validArtist, albumTitle].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return nil }

        for country in ITunesProvider.storefronts {
            let searchURL = requestURL("https://itunes.apple.com/search", [
                ("term", term),
                ("entity", "album"),
                ("limit", "8"),
                ("country", country)
            ])
            guard let response = try? await fetchJSON(ITunesAlbumSearchResponse.self, searchURL, client: client),
                  !response.results.isEmpty else { continue }

            let match = bestAlbumMatch(in: response.results, targetArtist: validArtist, targetAlbum: albumTitle)
            guard let match else { continue }

            var payload = ITunesAlbumPayload(
                albumURLString: match.collectionViewUrl,
                trackURLsByTitle: [:],
                releaseDateText: Self.formatReleaseDate(match.releaseDate),
                copyright: match.copyright?.trimmed.nilIfEmpty
            )

            if let collectionId = match.collectionId {
                payload.trackURLsByTitle = await fetchTrackURLs(collectionId: collectionId, country: country)
            }
            return payload
        }
        return nil
    }

    private func fetchTrackURLs(collectionId: Int64, country: String) async -> [String: String] {
        struct LookupResponse: Decodable {
            var results: [TrackItem] = []
        }
        struct TrackItem: Decodable {
            var wrapperType: String?
            var trackName: String?
            var trackViewUrl: String?
        }
        let lookupURL = requestURL("https://itunes.apple.com/lookup", [
            ("id", String(collectionId)),
            ("entity", "song"),
            ("country", country)
        ])
        guard let response = try? await fetchJSON(LookupResponse.self, lookupURL, client: client) else { return [:] }
        var map: [String: String] = [:]
        for item in response.results where item.wrapperType == "track" {
            if let name = item.trackName?.trimmed, !name.isEmpty, let url = item.trackViewUrl {
                map[Self.normalizeKey(name)] = url
            }
        }
        return map
    }

    private func fetchRealUPC(artist: String, albumTitle: String) async -> String? {
        // 1. MusicBrainz release search (`barcode` field)
        if let mbBarcode = await fetchMusicBrainzUPC(artist: artist, albumTitle: albumTitle) {
            return mbBarcode
        }
        // 2. Deezer album search + album detail (`upc` field)
        if let dzBarcode = await fetchDeezerUPC(artist: artist, albumTitle: albumTitle) {
            return dzBarcode
        }
        return nil
    }

    private func fetchMusicBrainzUPC(artist: String, albumTitle: String) async -> String? {
        struct MBResponse: Decodable {
            var releases: [MBRelease] = []
        }
        struct MBRelease: Decodable {
            var title: String?
            var barcode: String?
            var artistCredit: [MusicBrainzSearchResponse.Credit]?

            enum CodingKeys: String, CodingKey {
                case title, barcode
                case artistCredit = "artist-credit"
            }
        }
        let safeAlbum = albumTitle.replacingOccurrences(of: "\"", with: "")
        let safeArtist = artist.replacingOccurrences(of: "\"", with: "")
        let query: String
        if !safeArtist.isEmpty && safeArtist.caseInsensitiveCompare(unknownArtist) != .orderedSame {
            query = "release:\"\(safeAlbum)\" AND artist:\"\(safeArtist)\""
        } else {
            query = "release:\"\(safeAlbum)\""
        }
        let url = requestURL("https://musicbrainz.org/ws/2/release", [
            ("query", query),
            ("fmt", "json"),
            ("limit", "10")
        ])
        guard let response = try? await fetchJSON(MBResponse.self, url, client: client) else { return nil }
        let targetAlbumKey = Self.normalizeKey(albumTitle)
        for release in response.releases {
            guard let raw = release.barcode, let normalized = UPCABarcodeEncoder.normalizeToUPCA(raw) else { continue }
            let relKey = Self.normalizeKey(release.title ?? "")
            if relKey == targetAlbumKey || relKey.contains(targetAlbumKey) || targetAlbumKey.contains(relKey) {
                return normalized
            }
        }
        return response.releases.compactMap { $0.barcode.flatMap(UPCABarcodeEncoder.normalizeToUPCA) }.first
    }

    private func fetchDeezerUPC(artist: String, albumTitle: String) async -> String? {
        struct SearchResp: Decodable {
            var data: [SearchAlbum] = []
        }
        struct SearchAlbum: Decodable {
            var id: Int64
            var title: String?
        }
        struct DetailResp: Decodable {
            var upc: String?
        }
        let validArtist = (artist.isEmpty || artist.caseInsensitiveCompare(unknownArtist) == .orderedSame) ? "" : artist
        let q = [validArtist, albumTitle].filter { !$0.isEmpty }.joined(separator: " ")
        guard !q.isEmpty else { return nil }
        let url = requestURL("https://api.deezer.com/search/album", [("q", q), ("limit", "5")])
        guard let search = try? await fetchJSON(SearchResp.self, url, client: client),
              let first = search.data.first else { return nil }
        let detailURL = URL(string: "https://api.deezer.com/album/\(first.id)")!
        guard let detail = try? await fetchJSON(DetailResp.self, detailURL, client: client),
              let upc = detail.upc else { return nil }
        return UPCABarcodeEncoder.normalizeToUPCA(upc)
    }

    private func bestAlbumMatch(
        in items: [ITunesAlbumItem],
        targetArtist: String,
        targetAlbum: String
    ) -> ITunesAlbumItem? {
        let aKey = Self.normalizeKey(targetAlbum)
        let rKey = Self.normalizeKey(targetArtist)
        var best: (item: ITunesAlbumItem, score: Int)?
        for item in items {
            let s = score(album: item.collectionName, artist: item.artistName, aKey: aKey, rKey: rKey)
            if s > 0, best.map({ s > $0.score }) ?? true {
                best = (item, s)
            }
        }
        return best?.item
    }

    private func score(album: String?, artist: String?, aKey: String, rKey: String) -> Int {
        let lhsA = Self.normalizeKey(album ?? "")
        let lhsR = Self.normalizeKey(artist ?? "")
        var s = 0
        if lhsA == aKey { s += 10 }
        else if !aKey.isEmpty, lhsA.contains(aKey) || aKey.contains(lhsA) { s += 5 }
        if !rKey.isEmpty {
            if lhsR == rKey { s += 8 }
            else if lhsR.contains(rKey) || rKey.contains(lhsR) { s += 4 }
        }
        return s
    }

    nonisolated static func normalizeKey(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init)
            .joined()
    }

    private static func formatReleaseDate(_ iso: String?) -> String? {
        guard let iso, iso.count >= 10 else { return nil }
        let prefix = String(iso.prefix(10))
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: prefix) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMMM yyyy"
        return formatter.string(from: date)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Genuine 95-module UPC-A barcode encoder (L-codes, R-codes, guard bars, and check digit).
enum UPCABarcodeEncoder {
    private static let lPatterns = [
        "0001101", "0011001", "0010011", "0111101", "0100011",
        "0110001", "0101111", "0111011", "0110111", "0001011"
    ]
    private static let rPatterns = [
        "1110010", "1100110", "1101100", "1000010", "1011100",
        "1001110", "1010000", "1000100", "1001000", "1110100"
    ]

    static func normalizeToUPCA(_ raw: String) -> String? {
        let digitsOnly = raw.filter(\.isNumber)
        if digitsOnly.count == 12 {
            return digitsOnly
        }
        if digitsOnly.count == 13, digitsOnly.hasPrefix("0") {
            return String(digitsOnly.dropFirst())
        }
        if digitsOnly.count == 11 {
            let ints = digitsOnly.compactMap(\.wholeNumberValue)
            return digitsOnly + String(checkDigit(forFirstEleven: ints))
        }
        return nil
    }

    static func checkDigit(forFirstEleven digits: [Int]) -> Int {
        guard digits.count == 11 else { return 0 }
        var oddSum = 0
        var evenSum = 0
        for (idx, d) in digits.enumerated() {
            if idx.isMultiple(of: 2) { oddSum += d } else { evenSum += d }
        }
        let mod = (oddSum * 3 + evenSum) % 10
        return mod == 0 ? 0 : 10 - mod
    }

    /// Returns 95 booleans (`true` = bar) plus guard-bar mask (`true` = taller guard module).
    static func modules(for upc12: String) -> [(bar: Bool, guardBar: Bool)] {
        let digits = upc12.compactMap(\.wholeNumberValue)
        guard digits.count == 12 else { return [] }

        var result: [(Bool, Bool)] = []
        result.reserveCapacity(95)

        for bit in [true, false, true] { result.append((bit, true)) }
        for d in digits[0..<6] {
            for ch in lPatterns[d] { result.append((ch == "1", false)) }
        }
        for bit in [false, true, false, true, false] { result.append((bit, true)) }
        for d in digits[6..<12] {
            for ch in rPatterns[d] { result.append((ch == "1", false)) }
        }
        for bit in [true, false, true] { result.append((bit, true)) }
        return result
    }

    static func formattedDigits(_ upc12: String) -> String {
        let chars = Array(upc12)
        guard chars.count == 12 else { return upc12 }
        return "\(chars[0])  \(String(chars[1...5]))  \(String(chars[6...10]))  \(chars[11])"
    }
}

/// Interactive UPC-A album barcode matching Apple Music's album footer; tapping opens Apple Music.
struct AlbumBarcodeView: View {
    let upc: String
    let destinationURL: URL?
    let ink: Color
    let isLight: Bool

    @Environment(\.openURL) private var openURL

    var body: some View {
        let modules = UPCABarcodeEncoder.modules(for: upc)
        let digits = UPCABarcodeEncoder.formattedDigits(upc)

        Button {
            if let destinationURL {
                openURL(destinationURL)
            }
        } label: {
            VStack(spacing: 4) {
                Canvas { context, size in
                    guard !modules.isEmpty else { return }
                    let step = size.width / CGFloat(modules.count)
                    let dataHeight = size.height * 0.87
                    let barColor = ink.opacity(isLight ? 0.72 : 0.74)

                    var index = 0
                    while index < modules.count {
                        guard modules[index].bar else {
                            index += 1
                            continue
                        }
                        let isGuard = modules[index].guardBar
                        var end = index + 1
                        while end < modules.count && modules[end].bar && modules[end].guardBar == isGuard {
                            end += 1
                        }
                        let rect = CGRect(
                            x: CGFloat(index) * step,
                            y: 0,
                            width: CGFloat(end - index) * step,
                            height: isGuard ? size.height : dataHeight
                        )
                        context.fill(Path(rect), with: .color(barColor))
                        index = end
                    }
                }
                .frame(width: 118, height: 34)

                Text(digits)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink.opacity(isLight ? 0.68 : 0.70))
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(L("Open in Apple Music"))
        .accessibilityValue(digits)
    }
}
