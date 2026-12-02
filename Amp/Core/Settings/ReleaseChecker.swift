import Foundation
import Observation

/// The release stamp belongs to our build and survives stores rewriting the standard version keys.
enum AppBuildVersion {
    static func release(in info: [String: Any]) -> String? {
        // Read the old stamp only for previously exported IPAs and imported diagnostics.
        ["AmpReleaseTag", "ErhuReleaseTag"].compactMap { info[$0] as? String }.first { ReleaseVersion($0) != nil }
    }
    static func version(in info: [String: Any]) -> String {
        if let tag = release(in: info) { return tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
        return info["AmpMarketingVersion"] as? String ?? info["CFBundleShortVersionString"] as? String ?? "Development"
    }
    static func build(in info: [String: Any]) -> String {
        info["AmpBuildNumber"] as? String ?? info["CFBundleVersion"] as? String ?? "–"
    }
}

struct ReleaseVersion: Comparable, Equatable {
    let numbers: [Int]
    let suffix: [String]

    init?(_ tag: String) {
        let value = tag.lowercased().hasPrefix("v") ? String(tag.dropFirst()) : tag
        let canonical = value.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let parts = canonical.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts.first?.split(separator: ".").compactMap { Int($0) } ?? []
        guard (1...3).contains(numbers.count), numbers.count == parts[0].split(separator: ".", omittingEmptySubsequences: false).count,
              numbers.allSatisfy({ $0 >= 0 }), parts[0].allSatisfy({ $0.isNumber || $0 == "." }),
              parts.count == 1 || !parts[1].isEmpty else { return nil }
        self.numbers = numbers + Array(repeating: 0, count: 3 - numbers.count)
        suffix = parts.count == 2 ? parts[1].lowercased().split(separator: ".").map(String.init) : []
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.numbers != rhs.numbers { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
        if lhs.suffix.isEmpty != rhs.suffix.isEmpty { return !lhs.suffix.isEmpty }
        for (a, b) in zip(lhs.suffix, rhs.suffix) where a != b {
            if let x = Int(a), let y = Int(b) { return x < y }
            if Int(a) != nil { return true }
            if Int(b) != nil { return false }
            return a < b
        }
        return lhs.suffix.count < rhs.suffix.count
    }
}

struct AppRelease: Codable, Equatable, Sendable, Identifiable {
    struct Asset: Codable, Equatable, Sendable {
        let name: String
        let browser_download_url: URL
    }
    let id: Int64
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: URL
    let draft: Bool
    let prerelease: Bool
    var published_at: String? = nil
    let assets: [Asset]

    func download(animated: Bool) -> URL? {
        assets.first {
            let lower = $0.name.lowercased()
            let matchesVariant: Bool
            if animated {
                matchesVariant = lower.hasSuffix("-animated.ipa")
            } else {
                matchesVariant = lower.hasSuffix("-static.ipa")
                    || lower == "amp.ipa"
                    || (lower.hasPrefix("amp-") && lower.hasSuffix(".ipa") && !lower.hasSuffix("-animated.ipa"))
            }
            return matchesVariant && Self.official($0.browser_download_url)
        }?.browser_download_url
    }
    static func official(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com"
            && url.path.hasPrefix("/SRJW/amp/releases/")
    }
}

enum ReleaseCheckState: Equatable {
    case idle, checking, current, available(AppRelease), failed(String)
}

@MainActor @Observable
final class ReleaseChecker {
    static let shared = ReleaseChecker()
    static let interval: TimeInterval = 24 * 60 * 60
    static let foregroundInterval: TimeInterval = 5 * 60
    private(set) var state: ReleaseCheckState = .idle
    private(set) var checkedAt: Date?
    private let client: any HTTPClient
    private let installed: String
    private let defaults: UserDefaults
    private let animated: Bool
    private var cooldown: Date?
    private var cooldownIsRateLimit = false
    private var openedAt: Date?
    private var foregroundAttemptAt: Date?
    private let clock: () -> Date
    private let automaticChecksEnabled: Bool
    private var offeredThisSession: Set<String> = []
    private var hasValidatedResponse = false
    private(set) var prompt: AppRelease?

    /// Refresh on activation; Library owns when the queued prompt can actually appear.
    func checkOnOpen() async {
        guard automaticChecksEnabled else { return }
        offerUpdateIfNeeded()
        let now = clock()
        if let openedAt, now.timeIntervalSince(openedAt) < 10 { return }
        openedAt = now
        foregroundAttemptAt = now
        await check(revalidateCache: true)
    }

    /// A release published while amp stays open must not require a visit to Updates.
    func checkInForeground() async {
        guard automaticChecksEnabled else { return }
        offerUpdateIfNeeded()
        let now = clock()
        if let foregroundAttemptAt, now.timeIntervalSince(foregroundAttemptAt) < Self.foregroundInterval { return }
        foregroundAttemptAt = now
        await check(revalidateCache: true)
    }

    private func offerUpdateIfNeeded() {
        guard hasValidatedResponse, case .available(let release) = state,
              !offeredThisSession.contains(release.tag_name),
              !(defaults.stringArray(forKey: Self.prefix + "ignored") ?? []).contains(release.tag_name) else { return }
        if let pending = prompt {
            // Refresh an unseen pending update, but never replace a sheet being read.
            guard !offeredThisSession.contains(pending.tag_name),
                  let newest = ReleaseVersion(release.tag_name),
                  let previous = ReleaseVersion(pending.tag_name), newest > previous else { return }
        }
        prompt = release
    }

    func promptDidAppear(_ release: AppRelease) {
        offeredThisSession.insert(release.tag_name)
    }

    private static var defaultAutomaticChecksEnabled: Bool {
        #if DEBUG
        // Deterministic UI probes opt in only with an injected local release client.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--amp-interaction-probe=") }) { return false }
        #endif
        return true
    }

    func dismissPrompt(ignore: Bool = false) {
        if let prompt { offeredThisSession.insert(prompt.tag_name) }
        if ignore, let prompt {
            var ignored = Set(defaults.stringArray(forKey: Self.prefix + "ignored") ?? [])
            ignored.insert(prompt.tag_name)
            defaults.set(Array(ignored).sorted(), forKey: Self.prefix + "ignored")
        }
        prompt = nil
    }
    private static let prefix = "amp.releases.SRJW.amp."

    init(client: any HTTPClient = URLSessionHTTPClient(cachePolicy: .reloadIgnoringLocalCacheData),
         installed: String = AppBuildVersion.release(in: Bundle.main.infoDictionary ?? [:]) ?? "v1.0-beta",
         defaults: UserDefaults = .standard, animated: Bool = BuildVariant.animated,
         clock: @escaping () -> Date = Date.init, automaticChecksEnabled: Bool? = nil) {
        self.client = client; self.installed = installed; self.defaults = defaults; self.animated = animated
        self.clock = clock; self.automaticChecksEnabled = automaticChecksEnabled ?? Self.defaultAutomaticChecksEnabled
        checkedAt = defaults.object(forKey: Self.prefix + "checkedAt") as? Date
        if let data = defaults.data(forKey: Self.prefix + "releases"), let releases = try? JSONDecoder().decode([AppRelease].self, from: data) {
            state = Self.result(releases, installed: installed, animated: animated)
        }
    }

    nonisolated static func result(_ releases: [AppRelease], installed: String, animated: Bool) -> ReleaseCheckState {
        guard let current = ReleaseVersion(installed) else { return .failed("This build has no valid release version.") }
        let valid = releases.filter { !$0.draft && AppRelease.official($0.html_url) && $0.download(animated: animated) != nil && ReleaseVersion($0.tag_name) != nil }
        let stable = valid.filter { !$0.prerelease }
        let compatible = stable.isEmpty ? valid : stable
        guard !compatible.isEmpty else { return .failed("No published IPA for this artwork variant was found.") }
        if let newest = compatible.max(by: { ReleaseVersion($0.tag_name)! < ReleaseVersion($1.tag_name)! }),
           ReleaseVersion(newest.tag_name)! > current { return .available(newest) }
        return .current
    }

    func check(manual: Bool = false, revalidateCache: Bool = false) async {
        guard state != .checking else { return }
        let now = clock()
        if let cooldown, cooldown > now {
            if cooldownIsRateLimit {
                if manual { state = .failed("GitHub is rate-limiting requests. Try again after \(cooldown.formatted(date: .omitted, time: .shortened)).") }
                return
            } else if !manual {
                return
            }
        }
        if !manual && !revalidateCache, let checkedAt, now.timeIntervalSince(checkedAt) < Self.interval { return }
        let previousState = state
        state = .checking
        var headers = ["Accept": "application/vnd.github+json", "User-Agent": "amp-iOS", "X-GitHub-Api-Version": "2022-11-28"]
        if let etag = defaults.string(forKey: Self.prefix + "etag") { headers["If-None-Match"] = etag }
        do {
            let (data, response) = try await client.get(URL(string: "https://api.github.com/repos/SRJW/amp/releases?per_page=30")!, headers: headers)
            if response.statusCode == 403 || response.statusCode == 429 {
                let retry = response.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 3600
                cooldown = response.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:)) ?? now.addingTimeInterval(retry)
                cooldownIsRateLimit = true
                state = .failed("GitHub temporarily limited update checks. Your app and music still work; try later.")
                return
            }
            cooldown = nil
            cooldownIsRateLimit = false
            let releases: [AppRelease]
            if response.statusCode == 304, let saved = defaults.data(forKey: Self.prefix + "releases") {
                releases = try JSONDecoder().decode([AppRelease].self, from: saved)
            } else {
                guard response.statusCode == 200 else { throw URLError(.badServerResponse) }
                releases = try JSONDecoder().decode([AppRelease].self, from: data)
                defaults.set(data, forKey: Self.prefix + "releases")
                defaults.set(response.value(forHTTPHeaderField: "ETag"), forKey: Self.prefix + "etag")
            }
            state = Self.result(releases, installed: installed, animated: animated)
            hasValidatedResponse = true
            if state == .current { prompt = nil }
            offerUpdateIfNeeded()
            if case .failed = state { return }
            checkedAt = now
            defaults.set(now, forKey: Self.prefix + "checkedAt")
        } catch is CancellationError {
            state = previousState
            openedAt = nil; foregroundAttemptAt = nil
        } catch let error as URLError where error.code == .cancelled {
            state = previousState
            openedAt = nil; foregroundAttemptAt = nil
        } catch {
            state = .failed("Couldn’t check GitHub Releases. Check your connection and try again.")
            cooldown = now.addingTimeInterval(60)
            cooldownIsRateLimit = false
        }
    }
}

enum BuildVariant {
    static var animated: Bool {
        #if AMP_ANIMATED_ART
        true
        #else
        false
        #endif
    }
}
