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
        let textHash: UInt64
        let sameLanguage: Bool
        let lines: [Int: String]
    }

    private(set) var activeSongId: Int64?
    private(set) var activeLanguage: String?
    private(set) var translatedLines: [Int: String] = [:]
    private(set) var isSameLanguage = false
    private(set) var isTranslating = false
    private(set) var translationFailed = false

    @ObservationIgnored private var memoryCache: [String: CachedTranslation] = [:]
    @ObservationIgnored private var activeTask: Task<Void, Never>?

    nonisolated private static var cacheDirectory: URL {
        LibraryPaths.cachesFolder.appendingPathComponent("lyrics-translations", isDirectory: true)
    }

    /// Deterministic 64-bit FNV-1a hash so disk cache survives process-randomized String.hashValue.
    nonisolated static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01B3
        }
        return hash
    }

    static func resolvedLanguageCode(for choice: AppLanguage, detectedSource: String? = nil) -> String {
        if choice != .system {
            return normalizedCode(choice.rawValue)
        }
        var seen = Set<String>()
        let preferred = Locale.preferredLanguages
            .map { normalizedCode($0) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        if let primary = preferred.first {
            if let detectedSource,
               detectedSource.caseInsensitiveCompare(primary) == .orderedSame,
               let secondary = preferred.dropFirst().first(where: { $0.caseInsensitiveCompare(detectedSource) != .orderedSame }) {
                return secondary
            }
            return primary
        }
        return normalizedCode(Locale.current.language.languageCode?.identifier ?? "en")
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
        translationFailed = false
    }

    func prepare(songId: Int64, lines: [LyricLine], targetLanguage: AppLanguage) {
        let rawLines = lines.map(\.text)
        let joined = rawLines.filter { !$0.isBlank && $0 != "♪" }.joined(separator: "\n")
        let detected = Self.detectedLanguageCode(for: joined)
        let targetCode = Self.resolvedLanguageCode(for: targetLanguage, detectedSource: detected)
        let hash = Self.stableHash(joined)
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
        translationFailed = false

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

        // Skip translation only when the lyrics match every resolved preferred language.
        if let detected, detected.caseInsensitiveCompare(targetCode) == .orderedSame {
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
            } else {
                self.translationFailed = true
            }
        }
    }

    private func diskURL(for key: String) -> URL {
        let safe = key.replacingOccurrences(of: "|", with: "_").replacingOccurrences(of: "/", with: "_")
        return Self.cacheDirectory.appendingPathComponent("\(safe).json")
    }

    private func loadFromDisk(key: String, hash: UInt64) -> CachedTranslation? {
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

    /// Parses indexed `[0] translated text` responses back into original line indices.
    nonisolated static func parseIndexedLines(_ translated: String, expecting indices: [Int]) -> [Int: String] {
        let validSet = Set(indices)
        var parsed: [Int: String] = [:]
        for rawLine in translated.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("["),
                  let close = trimmed.firstIndex(of: "]"),
                  let idx = Int(trimmed[trimmed.index(after: trimmed.startIndex)..<close].trimmingCharacters(in: .whitespaces)),
                  validSet.contains(idx) else { continue }
            let body = String(trimmed[trimmed.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { parsed[idx] = body }
        }
        return parsed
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
        let chunkSize = 20
        for start in stride(from: 0, to: indexed.count, by: chunkSize) {
            if Task.isCancelled { return [:] }
            let chunk = Array(indexed[start..<min(start + chunkSize, indexed.count)])
            let taggedPayload = chunk.map { "[\($0.0)] \($0.1)" }.joined(separator: "\n")
            if let translatedChunk = await fetchTranslation(taggedPayload, to: targetCode) {
                let mapped = parseIndexedLines(translatedChunk, expecting: chunk.map(\.0))
                if !mapped.isEmpty {
                    for (idx, original) in chunk {
                        if let text = mapped[idx], text.caseInsensitiveCompare(original) != .orderedSame {
                            output[idx] = text
                        }
                    }
                    // Retry only any few missed lines as one small unprefixed sub-batch if counts line up.
                    let missed = chunk.filter { mapped[$0.0] == nil }
                    if !missed.isEmpty, missed.count <= 6,
                       let retryText = await fetchTranslation(missed.map(\.1).joined(separator: "\n"), to: targetCode) {
                        let split = retryText.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                        if split.count == missed.count {
                            for (offset, item) in missed.enumerated() where split[offset].caseInsensitiveCompare(item.1) != .orderedSame {
                                output[item.0] = split[offset]
                            }
                        }
                    }
                    continue
                }
                // Fallback plain newline mapping when markers were stripped.
                let split = translatedChunk.components(separatedBy: "\n")
                if split.count == chunk.count {
                    for (offset, item) in chunk.enumerated() {
                        let t = split[offset].trimmingCharacters(in: .whitespacesAndNewlines)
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
        let hosts = [
            "https://translate.googleapis.com/translate_a/single",
            "https://clients5.google.com/translate_a/single",
        ]
        for base in hosts {
            var components = URLComponents(string: base)
            components?.queryItems = [
                URLQueryItem(name: "client", value: "gtx"),
                URLQueryItem(name: "sl", value: "auto"),
                URLQueryItem(name: "tl", value: targetCode),
                URLQueryItem(name: "dt", value: "t"),
                URLQueryItem(name: "q", value: text),
            ]
            guard let url = components?.url else { continue }
            var request = URLRequest(url: url, timeoutInterval: 10)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let segments = json.first as? [Any] else { continue }
            var combined = ""
            for seg in segments {
                if let pair = seg as? [Any], let piece = pair.first as? String {
                    combined += piece
                }
            }
            if !combined.isEmpty { return combined }
        }
        return nil
    }
}
