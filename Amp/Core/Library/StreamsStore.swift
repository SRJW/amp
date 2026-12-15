import Foundation
import Observation

struct AudioStream: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var urlString: String
    var addedAt: Int64

    var url: URL? {
        guard let parsed = URL(string: urlString.trimmed),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "rtsp",
              parsed.host != nil else { return nil }
        return parsed
    }

    var displayName: String {
        if !name.trimmed.isEmpty { return name.trimmed }
        return url?.host ?? urlString
    }
}

@MainActor
@Observable
final class StreamsStore {
    static let shared = StreamsStore()

    private(set) var streams: [AudioStream] = []
    @ObservationIgnored private let store: JSONStore<[AudioStream]>

    init(store: JSONStore<[AudioStream]>? = nil) {
        self.store = store ?? JSONStore<[AudioStream]>(name: "streams.json", debounce: .milliseconds(150))
        self.streams = (self.store.load() ?? []).sorted { $0.addedAt > $1.addedAt }
    }

    @discardableResult
    func add(name: String, urlString: String) -> AudioStream? {
        let cleanedURL = urlString.trimmed
        guard AudioStream(name: name, urlString: cleanedURL, addedAt: 0).url != nil else { return nil }
        let cleanedName = name.trimmed
        if let existingIndex = streams.firstIndex(where: { $0.urlString.caseInsensitiveCompare(cleanedURL) == .orderedSame }) {
            if !cleanedName.isEmpty {
                streams[existingIndex].name = cleanedName
            }
            saveNow()
            return streams[existingIndex]
        }
        let item = AudioStream(name: cleanedName, urlString: cleanedURL, addedAt: LibraryDatabase.now())
        streams.insert(item, at: 0)
        saveNow()
        return item
    }

    func update(_ stream: AudioStream, name: String, urlString: String) -> Bool {
        let cleanedURL = urlString.trimmed
        guard AudioStream(name: name, urlString: cleanedURL, addedAt: 0).url != nil,
              let index = streams.firstIndex(where: { $0.id == stream.id }) else { return false }
        streams[index].name = name.trimmed
        streams[index].urlString = cleanedURL
        saveNow()
        return true
    }

    func delete(_ stream: AudioStream) {
        streams.removeAll { $0.id == stream.id }
        saveNow()
    }

    @discardableResult
    func importPlaylistText(_ text: String) -> Int {
        let parsed = Self.parsePlaylistText(text)
        guard !parsed.isEmpty else { return 0 }
        var addedCount = 0
        for entry in parsed {
            let existed = streams.contains { $0.urlString.caseInsensitiveCompare(entry.urlString.trimmed) == .orderedSame }
            if add(name: entry.name, urlString: entry.urlString) != nil, !existed {
                addedCount += 1
            }
        }
        return addedCount
    }

    /// Parses `#EXTM3U`, `.pls`, or newline-separated URL lists into stream title + URL pairs.
    nonisolated static func parsePlaylistText(_ text: String) -> [(name: String, urlString: String)] {
        let lines = text.components(separatedBy: .newlines).map(\.trimmed).filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }

        if lines.contains(where: { $0.lowercased() == "[playlist]" || $0.lowercased().hasPrefix("file1=") }) {
            var urls: [String: String] = [:]
            var titles: [String: String] = [:]
            for line in lines {
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = String(line[..<eq]).trimmed.lowercased()
                let value = String(line[line.index(after: eq)...]).trimmed
                if key.hasPrefix("file") {
                    urls[String(key.dropFirst(4))] = value
                } else if key.hasPrefix("title") {
                    titles[String(key.dropFirst(5))] = value
                }
            }
            let sortedKeys = urls.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
            return sortedKeys.compactMap { key in
                guard let url = urls[key], AudioStream(name: "", urlString: url, addedAt: 0).url != nil else { return nil }
                return (titles[key] ?? "", url)
            }
        }

        var items: [(name: String, urlString: String)] = []
        var pendingTitle = ""
        for line in lines {
            if line.hasPrefix("#EXTINF:") {
                if let comma = line.firstIndex(of: ",") {
                    pendingTitle = String(line[line.index(after: comma)...]).trimmed
                }
                continue
            }
            if line.hasPrefix("#") { continue }
            if AudioStream(name: "", urlString: line, addedAt: 0).url != nil {
                items.append((pendingTitle, line))
                pendingTitle = ""
            }
        }
        return items
    }

    private func saveNow() {
        store.saveNow(streams)
    }
}
