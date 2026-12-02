import Foundation

private actor ReleaseHTTP: HTTPClient {
    let payload: Data
    private(set) var requests: [URL] = []
    init(_ payload: Data) { self.payload = payload }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        requests.append(url)
        return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

/// CI-only authentication avoids the shared runner IP's anonymous API quota.
/// This file is compiled as a test executable and is never included in the app.
private struct CIReleaseHTTP: HTTPClient {
    let token: String?
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var requestHeaders = headers
        if url.host == "api.github.com", url.path == "/repos/SRJW/amp/releases",
           let token, !token.isEmpty {
            requestHeaders["Authorization"] = "Bearer " + token
        }
        return try await URLSessionHTTPClient(cachePolicy: .reloadIgnoringLocalCacheData).get(url, headers: requestHeaders)
    }
}

@main struct ReleaseChecks {
    @MainActor static func main() async throws {
        precondition(AppBuildVersion.release(in: ["ErhuReleaseTag": "v0.1.0-amp.154"]) == "v0.1.0-amp.154")
        precondition(AppBuildVersion.release(in: ["AmpReleaseTag": "v0.1.0-amp.155", "ErhuReleaseTag": "v0.1.0-amp.154"]) == "v0.1.0-amp.155")
        let resigned: [String: Any] = ["AmpReleaseTag": "v0.1.0-amp.80", "CFBundleShortVersionString": "1.0.1",
                                       "CFBundleVersion": "1", "AmpBuildNumber": "80"]
        precondition(AppBuildVersion.version(in: resigned) == "0.1.0-amp.80")
        precondition(AppBuildVersion.build(in: resigned) == "80")
        precondition(AppBuildVersion.version(in: ["AmpReleaseTag": "$(AMP_RELEASE_TAG)", "AmpMarketingVersion": "0.1.0"]) == "0.1.0")
        let download = URL(string: "https://github.com/SRJW/amp/releases/download/v0.1.0-amp.41/amp.ipa")!
        let update = AppRelease(id: 41, tag_name: "v0.1.0-amp.41", name: "amp", body: nil,
                                html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/v0.1.0-amp.41")!,
                                draft: false, prerelease: true,
                                assets: [.init(name: "amp.ipa", browser_download_url: download)])
        precondition(update.download(animated: false) == download)
        precondition(update.download(animated: true) == nil)
        let versionedDownload = URL(string: "https://github.com/SRJW/amp/releases/download/v1.1.210/amp-v1.1.210.ipa")!
        let versionedUpdate = AppRelease(id: 210, tag_name: "v1.1.210", name: "amp v1.1.210", body: nil,
                                         html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/v1.1.210")!,
                                         draft: false, prerelease: true,
                                         assets: [.init(name: "amp-v1.1.210.ipa", browser_download_url: versionedDownload)])
        precondition(versionedUpdate.download(animated: false) == versionedDownload)
        precondition(versionedUpdate.download(animated: true) == nil)
        precondition(ReleaseChecker.result([update, versionedUpdate], installed: "v0.1.0-amp.209", animated: false) == .available(versionedUpdate))
        precondition(ReleaseChecker.result([update], installed: "v0.1.0-amp.35", animated: false) == .available(update))
        precondition(ReleaseChecker.result([update], installed: update.tag_name, animated: false) == .current)
        precondition(!AppRelease.official(URL(string: "https://github.com/another/amp/releases/tag/v9")!))
        precondition(!AppRelease.official(URL(string: "https://github.com/SRJW/amp-malicious/releases/tag/v9")!))
        let suite = "amp-release-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // An old repository cache must not suppress a fresh update check.
        defaults.set(Date(), forKey: "amp.releases.checkedAt")
        defaults.set("old-etag", forKey: "amp.releases.etag")
        let client = ReleaseHTTP(try JSONEncoder().encode([update]))
        let checker = ReleaseChecker(client: client, installed: "v0.1.0-amp.35", defaults: defaults, animated: false)
        await checker.check()
        precondition(checker.state == .available(update))
        let requests = await client.requests
        precondition(requests == [URL(string: "https://api.github.com/repos/SRJW/amp/releases?per_page=30")!])
        let reopened = ReleaseChecker(client: client, installed: "v0.1.0-amp.35", defaults: defaults, animated: false)
        precondition(reopened.state == .available(update))
        // A release published while Library remains open is detected without opening Updates.
        let pollingSuite = "amp-release-poll." + UUID().uuidString
        let pollingDefaults = UserDefaults(suiteName: pollingSuite)!
        defer { pollingDefaults.removePersistentDomain(forName: pollingSuite) }
        var now = Date()
        let changing = ChangingReleaseHTTP(try JSONEncoder().encode([update]))
        let polling = ReleaseChecker(client: changing, installed: update.tag_name, defaults: pollingDefaults,
                                     animated: false, clock: { now }, automaticChecksEnabled: true)
        await polling.checkOnOpen()
        precondition(polling.state == .current && polling.prompt == nil)
        await changing.replace(try JSONEncoder().encode([versionedUpdate]))
        now.addTimeInterval(ReleaseChecker.foregroundInterval - 1)
        await polling.checkInForeground()
        precondition(polling.prompt == nil)
        now.addTimeInterval(1)
        await polling.checkInForeground()
        precondition(polling.prompt == versionedUpdate)
        let pollingCount = await changing.count
        precondition(pollingCount == 2)
        polling.promptDidAppear(versionedUpdate)
        polling.dismissPrompt()
        now.addTimeInterval(ReleaseChecker.foregroundInterval)
        await polling.checkInForeground()
        precondition(polling.prompt == nil, "The same update must not nag after dismissal")

        // Verify that the current public GitHub response actually passes the app's decoder and filter.
        let live = ReleaseChecker(client: CIReleaseHTTP(token: ProcessInfo.processInfo.environment["AMP_CI_GITHUB_TOKEN"]),
                                  installed: "v0.1.0-amp.1", defaults: defaults, animated: false)
        await live.check(manual: true)
        guard case .available(let release) = live.state else {
            fatalError("Live GitHub release detection failed: \(live.state)")
        }
        print("Release detection passed: migrated endpoint, cache, version comparison, URL validation and live \(release.tag_name)")
    }
}

private actor ChangingReleaseHTTP: HTTPClient {
    var payload: Data
    private(set) var count = 0
    init(_ payload: Data) { self.payload = payload }
    func replace(_ data: Data) { payload = data }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        count += 1
        return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
