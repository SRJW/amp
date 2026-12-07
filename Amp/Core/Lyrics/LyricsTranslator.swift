import Foundation
import NaturalLanguage
import Observation

/// Detects lyric language on-device and translates non-matching tracks line-by-line with disk caching.
@MainActor
@Observable
final class LyricsTranslationStore {
    static let shared = LyricsTranslationStore()

    struct CachedTranslation: Codable {
        let targetLanguage: String
        let textHash: Int
        let sameLanguage: Bool
        let lines: [Int: String]
    }

    private(set) var activeSongId: Int64?
    private(set) var activeLanguage: String?
    private(set) var translatedLines: [Int: String] = [:]
    private(set) var isSameLanguage = false
    private(set) var isTranslating = false

    @ObservationIgnored private var memoryCache: [String: CachedTranslation] = [:]
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    nonisolated private static var cacheDirectory: URL {
        LibraryPaths.cachesFolder.appendingPathComponent("lyrics-translations", isDirectory: true)
    }

    static func resolvedLanguageCode(for choice: AppLanguage) -> String {
        if choice != .system {
            return normalizedCode(choice.rawValue)
        }
        let preferred = Locale.preferredLanguages.first ?? Locale.current.language.languageCode?.identifier ?? "en"
        return normalizedCode(preferred)
    }

    nonisolated static func normalizedCode(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("zh-hans") || lower.hasPrefix("zh_hans") || lower == "zh-cn" { return "zh-CN" }
        if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh_hant") || lower == "zh-tw" { return "zh-TW" }
        if lower.hasPrefix("zh") { return "zh-CN" }
        if let dash = lower.firstIndex(of: "-") { return String(lower[..<dash]) }
        if let under = lower.firstIndex(of: "_") { return String(lower[..<under]) }
        return lower
    }

    nonisolated static func detectedLanguageCode(for text: String) -> String? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleaned.count >= 16 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(cleaned)
        guard let dominant = recognizer.dominantLanguage, dominant != .undetermined else { return nil }
        return normalizedCode(dominant.rawValue)
    }

    func clear() {
        activeTask?.cancel()
        activeTask = nil
        activeSongId = nil
        activeLanguage = nil
        translatedLines = [:]
        isSameLanguage = false
        isTranslating = false
    }

    func prepare(songId: Int64, lines: [LyricLine], targetLanguage: AppLanguage) {
        let targetCode = Self.resolvedLanguageCode(for: targetLanguage)
        let rawLines = lines.map(\.text)
        let joined = rawLines.filter { !$0.isBlank && $0 != "♪" }.joined(separator: "\n")
        let hash = joined.hashValue
        let key = "\(songId)|\(targetCode)|\(hash)"

        if activeSongId == songId, activeLanguage == targetCode, !isTranslating,
           (!translatedLines.isEmpty || isSameLanguage) {
            return
        }

        activeTask?.cancel()
        activeSongId = songId
        activeLanguage = targetCode
        translatedLines = [:]
        isSameLanguage = false

        if joined.isBlank {
            isTranslating = false
            return
        }

        if let cached = memoryCache[key] ?? loadFromDisk(key: key, hash: hash) {
            memoryCache[key] = cached
            translatedLines = cached.lines
            isSameLanguage = cached.sameLanguage
            isTranslating = false
            return
        }

        // Skip translation when the lyrics are already in the user's target language.
        if let detected = Self.detectedLanguageCode(for: joined),
           detected.caseInsensitiveCompare(targetCode) == .orderedSame {
            let entry = CachedTranslation(targetLanguage: targetCode, textHash: hash, sameLanguage: true, lines: [:])
            memoryCache[key] = entry
            saveToDisk(entry, key: key)
            isSameLanguage = true
            translatedLines = [:]
            isTranslating = false
            return
        }

        isTranslating = true
        activeTask = Task { [weak self] in
            let result = await Self.translateLines(rawLines, to: targetCode)
            guard !Task.isCancelled, let self,
                  self.activeSongId == songId, self.activeLanguage == targetCode else { return }
            self.isTranslating = false
            if !result.isEmpty {
                let entry = CachedTranslation(targetLanguage: targetCode, textHash: hash, sameLanguage: false, lines: result)
                self.memoryCache[key] = entry
                self.saveToDisk(entry, key: key)
                self.translatedLines = result
            }
        }
    }

    private func diskURL(for key: String) -> URL {
        let safe = key.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "/", with: "_")
        return Self.cacheDirectory.appendingPathComponent("\(safe).json")
    }

    private func loadFromDisk(key: String, hash: Int) -> CachedTranslation? {
        let url = diskURL(for: key)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CachedTranslation.self, from: data),
              decoded.textHash == hash else { return nil }
        return decoded
    }

    private func saveToDisk(_ entry: CachedTranslation, key: String) {
        let dir = Self.cacheDirectory
        let url = diskURL(for: key)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(entry) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    nonisolated private static func translateLines(_ lines: [String], to targetCode: String) async -> [Int: String] {
        var indexed: [(Int, String)] = []
        indexed.reserveCapacity(lines.count)
        for (i, text) in lines.enumerated() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "♪" else { continue }
            indexed.append((i, trimmed))
        }
        guard !indexed.isEmpty else { return [:] }

        var output: [Int: String] = [:]
        let chunkSize = 24
        for start in stride(from: 0, to: indexed.count, by: chunkSize) {
            if Task.isCancelled { return [:] }
            let chunk = Array(indexed[start..<min(start + chunkSize, indexed.count)])
            let joined = chunk.map(\.1).joined(separator: "\n")
            guard let translatedChunk = await fetchTranslation(joined, to: targetCode) else { continue }
            let split = translatedChunk.components(separatedBy: "\n")
            if split.count == chunk.count {
                for (offset, item) in chunk.enumerated() {
                    let t = split[offset].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty, t.caseInsensitiveCompare(item.1) != .orderedSame {
                        output[item.0] = t
                    }
                }
            } else {
                // Fallback line-by-line if a line count mismatch occurs
                for item in chunk {
                    if Task.isCancelled { return [:] }
                    if let single = await fetchTranslation(item.1, to: targetCode) {
                        let t = single.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !t.isEmpty, t.caseInsensitiveCompare(item.1) != .orderedSame {
                            output[item.0] = t
                        }
                    }
                }
            }
        }
        return output
    }

    nonisolated private static func fetchTranslation(_ text: String, to targetCode: String) async -> String? {
        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: targetCode),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let segments = json.first as? [Any] else { return nil }
        var combined = ""
        for seg in segments {
            if let pair = seg as? [Any], let piece = pair.first as? String {
                combined += piece
            }
        }
        return combined.isEmpty ? nil : combined
    }
}
