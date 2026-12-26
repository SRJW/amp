import AVFoundation
import CryptoKit
import Foundation
import Observation
import UIKit

struct AnimatedArtwork: Equatable, Sendable {
    let id: String
    let squareStreamURL: URL?
    let tallStreamURL: URL?
}

/// Looks up Apple Music's animated artwork streams through m8tec's public API.
/// Metadata lookup is opt-in, cached locally, and never runs on the audio-rendering thread.
@MainActor
@Observable
final class AnimatedArtworkStore {
    private struct APIResponse: Decodable {
        let url: String?
        let urlTall: String?
        enum CodingKeys: String, CodingKey {
            case url
            case urlTall = "url_tall"
        }
    }

    private struct CacheEntry: Codable {
        let squareURL: String?
        let tallURL: String?
        let fetchedAt: Date
    }

    private let endpoint = URL(string: "https://artwork.m8tec.top/api/v1/artwork/search")!
    private let cacheKey = "amp.animated-artwork.metadata.v1"
    private let cacheLifetime: TimeInterval = 60 * 60 * 24 * 30
    private var entries: [String: CacheEntry]

    init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let decoded = try? JSONDecoder().decode([String: CacheEntry].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    func artwork(for song: Song) async -> AnimatedArtwork? {
        let artist = song.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let album = song.album.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !artist.isEmpty, !album.isEmpty else { return nil }
        let key = Self.cacheKey(artist: artist, album: album)

        if let cached = entries[key], Date().timeIntervalSince(cached.fetchedAt) < cacheLifetime {
            return makeArtwork(cached, key: key)
        }

        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "artist", value: artist),
            URLQueryItem(name: "album", value: album),
            URLQueryItem(name: "title", value: song.title)
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("amp iOS animated artwork", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            if http.statusCode == 404 {
                save(CacheEntry(squareURL: nil, tallURL: nil, fetchedAt: Date()), for: key)
                return nil
            }
            guard (200..<300).contains(http.statusCode) else { return nil }
            let result = try JSONDecoder().decode(APIResponse.self, from: data)
            let square = validStreamURL(result.url)
            let tall = validStreamURL(result.urlTall)
            let entry = CacheEntry(
                squareURL: square?.absoluteString,
                tallURL: tall?.absoluteString,
                fetchedAt: Date()
            )
            save(entry, for: key)
            return makeArtwork(entry, key: key)
        } catch {
            return nil
        }
    }

    /// Produces a preview frame on demand for Apple's Lock Screen animated-artwork API.
    func previewImage(for streamURL: URL) async -> UIImage? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let asset = AVURLAsset(url: streamURL)
                let generator = AVAssetImageGenerator(asset: asset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 1200, height: 1600)
                let image = try? generator.copyCGImage(
                    at: CMTime(seconds: 0.35, preferredTimescale: 600),
                    actualTime: nil
                )
                continuation.resume(returning: image.map(UIImage.init(cgImage:)))
            }
        }
    }

    /// Apple's system artwork handler requires a local video file, not a remote HLS URL.
    /// Export only when the Lock Screen asks for the asset and keep the result cached.
    func localVideoFile(for streamURL: URL, artworkID: String) async -> URL? {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AnimatedArtwork", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutableDirectory = directory
            try mutableDirectory.setResourceValues(values)
        } catch {
            return nil
        }

        let digest = SHA256.hash(data: Data(artworkID.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let destination = directory.appendingPathComponent("\(digest).mp4")
        if FileManager.default.fileExists(atPath: destination.path) { return destination }

        let asset = AVURLAsset(url: streamURL)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { return nil }
        let outputType: AVFileType
        let fileExtension: String
        if exporter.supportedFileTypes.contains(.mp4) {
            outputType = .mp4
            fileExtension = "mp4"
        } else if exporter.supportedFileTypes.contains(.mov) {
            outputType = .mov
            fileExtension = "mov"
        } else {
            return nil
        }
        let outputURL = directory.appendingPathComponent("\(digest).\(fileExtension)")
        if FileManager.default.fileExists(atPath: outputURL.path) { return outputURL }

        exporter.outputURL = outputURL
        exporter.outputFileType = outputType
        exporter.shouldOptimizeForNetworkUse = true
        guard let duration = try? await asset.load(.duration),
              duration.isNumeric, duration.seconds > 0 else { return nil }
        let clipDuration = min(duration.seconds, 20)
        exporter.timeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: clipDuration, preferredTimescale: 600)
        )

        return await withCheckedContinuation { continuation in
            exporter.exportAsynchronously {
                if exporter.status == .completed {
                    continuation.resume(returning: outputURL)
                } else {
                    try? FileManager.default.removeItem(at: outputURL)
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func validStreamURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), url.scheme == "https" else { return nil }
        return url
    }

    private func makeArtwork(_ entry: CacheEntry, key: String) -> AnimatedArtwork? {
        let square = validStreamURL(entry.squareURL)
        let tall = validStreamURL(entry.tallURL)
        guard square != nil || tall != nil else { return nil }
        let identity = [key, square?.absoluteString ?? "", tall?.absoluteString ?? ""].joined(separator: "|")
        return AnimatedArtwork(id: identity, squareStreamURL: square, tallStreamURL: tall)
    }

    private func save(_ entry: CacheEntry, for key: String) {
        entries[key] = entry
        if entries.count > 200 {
            entries = entries.sorted { $0.value.fetchedAt > $1.value.fetchedAt }
                .prefix(150)
                .reduce(into: [:]) { $0[$1.key] = $1.value }
        }
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    private static func cacheKey(artist: String, album: String) -> String {
        [artist, album].map {
            $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.joined(separator: "|")
    }
}
