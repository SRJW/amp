import Foundation
import XCTest
@testable import Amp

final class ReleaseAndDiscoveryTests: XCTestCase {
    func testWhatsNewBelongsToTheInstalledBinaryAndNeverAnotherVersion() throws {
        let installed = try XCTUnwrap(AppBuildVersion.release(in: Bundle.main.infoDictionary ?? [:]))
        let notes = try XCTUnwrap(WhatsNewNotes.notes(for: installed, installed: installed))
        XCTAssertFalse(notes.isEmpty)
        XCTAssertNil(WhatsNewNotes.notes(for: "v999.0.0", installed: installed))
        XCTAssertNil(WhatsNewNotes.notes(for: installed, installed: nil))
        XCTAssertFalse(notes.new.isEmpty)
        XCTAssertFalse(notes.fixes.isEmpty)
        XCTAssertTrue(notes.fixes.allSatisfy { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
    }

    func testWhatsNewIsShownOncePerInstalledVersion() {
        let name = "amp.whats-new-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertNil(WhatsNewNotes.pending(installed: "v1.1.1", defaults: defaults))
        XCTAssertEqual(WhatsNewNotes.pending(installed: "v1.1.2", defaults: defaults), "v1.1.2")
        WhatsNewNotes.markSeen("v1.1.2", defaults: defaults)
        XCTAssertNil(WhatsNewNotes.pending(installed: "v1.1.2", defaults: defaults))
    }

    func testNumericVersionsAndBetaOrdering() throws {
        XCTAssertLessThan(try XCTUnwrap(ReleaseVersion("v1.0-beta.2")), try XCTUnwrap(ReleaseVersion("v1.0-beta.10")))
        XCTAssertLessThan(try XCTUnwrap(ReleaseVersion("v1.0-beta")), try XCTUnwrap(ReleaseVersion("1.0.0")))
        XCTAssertLessThan(try XCTUnwrap(ReleaseVersion("1.9")), try XCTUnwrap(ReleaseVersion("1.10")))
        XCTAssertEqual(ReleaseVersion("1.0.0+build.12"), ReleaseVersion("1.0"))
        for invalid in ["", "-1", "1..0", "latest", "1.0-", "1.2.3.4"] { XCTAssertNil(ReleaseVersion(invalid), invalid) }
    }

    @MainActor func testSameBetaDoesNotOfferItselfAndNewBetaUsesCorrectVariant() {
        XCTAssertEqual(ReleaseChecker.result([release("v1.0-beta")], installed: "v1.0-beta", animated: false), .current)
        let update = release("v1.0-beta.2")
        XCTAssertEqual(ReleaseChecker.result([update], installed: "v1.0-beta", animated: false), .available(update))
        XCTAssertTrue(update.download(animated: false)!.lastPathComponent.hasSuffix("-static.ipa"))
        XCTAssertTrue(update.download(animated: true)!.lastPathComponent.hasSuffix("-animated.ipa"))
        let draft = release("v9.0", draft: true)
        XCTAssertEqual(ReleaseChecker.result([draft, release("v1.0-beta")], installed: "v1.0-beta", animated: false), .current)
    }

    @MainActor func testNetworkFailureIsNotReportedAsUpToDateAndRateLimitAvoidsRequests() async {
        let client = ReleaseHTTP(status: 429, payload: Data())
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await checker.check(manual: true)
        guard case .failed = checker.state else { return XCTFail("429 is not a current-version response") }
        await checker.check(manual: true)
        let count = await client.count
        XCTAssertEqual(count, 1)
        XCTAssertNil(checker.checkedAt)
    }

    @MainActor func testAutomaticChecksAreCachedButManualChecksStillWork() async throws {
        let client = ReleaseHTTP(status: 200, payload: try JSONEncoder().encode([release("v1.0-beta")]))
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await checker.check()
        await checker.check()
        let automatic = await client.count
        XCTAssertEqual(automatic, 1)
        await checker.check(manual: true)
        let manual = await client.count
        XCTAssertEqual(manual, 2)
        XCTAssertEqual(checker.state, .current)
    }

    @MainActor func testOlderPreferencesKeepDiscoveryAndDoNotResetTheme() throws {
        let old = Data(#"{"theme":"dark","startSection":"vybe"}"#.utf8)
        let value = try JSONDecoder().decode(AppSettings.Stored.self, from: old)
        XCTAssertEqual(value.startSection, "vybe", "Old settings still decode without enabling the retired screen")
        XCTAssertFalse(value.introductionCompleted)
        XCTAssertEqual(value.theme, .dark)
        XCTAssertEqual(value.typeface, .system)
        XCTAssertFalse(value.boldText)
        XCTAssertFalse(IntroductionPage.pages().contains { $0.id == "vybe" })
    }

    @MainActor func testBoldTextPersistsAlongsideEveryFontStyle() throws {
        for style in AppTypeface.allCases {
            var stored = AppSettings.Stored()
            stored.typeface = style
            stored.boldText = true
            let restored = try JSONDecoder().decode(AppSettings.Stored.self, from: JSONEncoder().encode(stored))
            XCTAssertEqual(restored.typeface, style)
            XCTAssertTrue(restored.boldText)
        }
    }

    func testLoopingPagesWrapInBothDirectionsWithoutExtraDots() {
        XCTAssertEqual(Array(LoopingPages.indices(count: 3)), [0, 1, 2, 3, 4])
        XCTAssertEqual(LoopingPages.logical(0, count: 3), 2)
        XCTAssertEqual(LoopingPages.settled(0, count: 3), 3)
        XCTAssertEqual(LoopingPages.logical(4, count: 3), 0)
        XCTAssertEqual(LoopingPages.settled(4, count: 3), 1)
        XCTAssertEqual(Array(LoopingPages.indices(count: 1)), [0])
        XCTAssertTrue(LoopingPages.indices(count: 0).isEmpty)
    }

    @MainActor func testLaunchRevalidatesCachedReleaseAndIgnoreSurvivesRelaunch() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let update = release("v1.0-beta.2")
        let client = ReleaseHTTP(status: 200, payload: try JSONEncoder().encode([update]))
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await checker.checkOnOpen()
        XCTAssertEqual(checker.prompt, update)
        checker.dismissPrompt(ignore: true)
        let reopened = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await reopened.checkOnOpen()
        XCTAssertNil(reopened.prompt)
        XCTAssertEqual(reopened.state, .available(update), "Manual settings still show ignored updates")
        let requests = await client.count
        XCTAssertEqual(requests, 2, "A new opening revalidates even a fresh persisted cache")
        let newer = release("v1.0-beta.3")
        let next = ReleaseChecker(client: ReleaseHTTP(status: 200, payload: try JSONEncoder().encode([newer])), installed: "v1.0-beta", defaults: defaults, animated: false)
        await next.checkOnOpen()
        XCTAssertEqual(next.prompt, newer, "Ignoring one version must not hide future versions")
    }

    @MainActor func testSkipOnlyLastsForThisSessionAndCurrentBuildStaysSilent() async throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let client = ReleaseHTTP(status: 200, payload: try JSONEncoder().encode([release("v1.0-beta.2")]))
        let first = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await first.checkOnOpen(); first.dismissPrompt()
        XCTAssertNil(first.prompt)
        let reopened = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await reopened.checkOnOpen()
        XCTAssertNotNil(reopened.prompt)
        let current = ReleaseChecker(client: client, installed: "v1.0-beta.2", defaults: defaults, animated: false)
        await current.checkOnOpen()
        XCTAssertNil(current.prompt)
    }

    @MainActor func testForegroundFindsNewReleaseWithoutVisitingUpdatesAndDoesNotRepeatDismissedPrompt() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let current = release("v1.0-beta"), newer = release("v1.0-beta.2")
        var now = Date()
        let client = ChangingUpdateHTTP(payload: try JSONEncoder().encode([current]))
        let checker = ReleaseChecker(client: client, installed: current.tag_name, defaults: defaults,
                                     animated: false, clock: { now }, automaticChecksEnabled: true)
        await checker.checkOnOpen()
        XCTAssertEqual(checker.state, .current)
        await client.replace(try JSONEncoder().encode([newer]))
        now.addTimeInterval(ReleaseChecker.foregroundInterval - 1)
        await checker.checkInForeground()
        XCTAssertNil(checker.prompt)
        now.addTimeInterval(1)
        await checker.checkInForeground()
        XCTAssertEqual(checker.prompt, newer)
        let count = await client.count
        XCTAssertEqual(count, 2)
        checker.promptDidAppear(newer)
        checker.dismissPrompt()
        now.addTimeInterval(ReleaseChecker.foregroundInterval)
        await checker.checkInForeground()
        XCTAssertNil(checker.prompt)
        XCTAssertEqual(checker.state, .available(newer))
    }

    @MainActor func testUnseenPendingPromptTracksNewestReleaseWithoutReplacingVisibleSheet() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var now = Date()
        let first = release("v1.0-beta.2"), next = release("v1.0-beta.3"), latest = release("v1.0-beta.4")
        let client = ChangingUpdateHTTP(payload: try JSONEncoder().encode([first]))
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults,
                                     animated: false, clock: { now }, automaticChecksEnabled: true)
        await checker.checkOnOpen()
        XCTAssertEqual(checker.prompt, first)
        await client.replace(try JSONEncoder().encode([next]))
        now.addTimeInterval(ReleaseChecker.foregroundInterval)
        await checker.checkInForeground()
        XCTAssertEqual(checker.prompt, next, "A user returning to Library must see the newest pending version")
        checker.promptDidAppear(next)
        await client.replace(try JSONEncoder().encode([latest]))
        now.addTimeInterval(ReleaseChecker.foregroundInterval)
        await checker.checkInForeground()
        XCTAssertEqual(checker.prompt, next, "An already visible update sheet must stay stable")
    }

    @MainActor func testManualRequestAlreadyInFlightStillPreparesLibraryPrompt() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = DeferredUpdateHTTP()
        let update = release("v1.0-beta.2")
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        let request = Task { await checker.check(manual: true) }
        await client.waitForRequest()
        await checker.checkOnOpen()
        XCTAssertNil(checker.prompt)
        await client.respond(try JSONEncoder().encode([update]))
        await request.value
        XCTAssertEqual(checker.prompt, update, "Detection must queue the prompt independently of which screen started the request")
    }

    @MainActor func testCachedReleaseIsRevalidatedBeforeLibraryOfferAndNotConsumedUntilPresented() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let update = release("v1.0-beta.2")
        let payload = try JSONEncoder().encode([update])
        defaults.set(payload, forKey: "amp.releases.SRJW.amp.releases")
        let client = DeferredUpdateHTTP()
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        let request = Task { await checker.checkOnOpen() }
        await client.waitForRequest()
        XCTAssertNil(checker.prompt, "Revalidate the cache before offering an update that may have been withdrawn")
        await client.respond(payload)
        await request.value
        XCTAssertEqual(checker.prompt, update, "A pending sheet must survive until Library can present it")
    }

    @MainActor func testCancelledActivationCanRetryImmediatelyWithoutReportingNetworkFailure() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let update = release("v1.0-beta.2")
        let client = ChangingUpdateHTTP(payload: try JSONEncoder().encode([update]), cancelFirst: true)
        let checker = ReleaseChecker(client: client, installed: "v1.0-beta", defaults: defaults, animated: false)
        await checker.checkOnOpen()
        XCTAssertEqual(checker.state, .idle)
        await checker.checkOnOpen()
        XCTAssertEqual(checker.prompt, update)
        let count = await client.count
        XCTAssertEqual(count, 2)
    }

    func testAmpReleaseOffersDirectIPAAndComparesBuildNumbers() throws {
        let tag = "v0.1.0-amp.25"
        let url = try XCTUnwrap(URL(string: "https://github.com/SRJW/amp/releases/download/\(tag)/amp.ipa"))
        let update = AppRelease(id: 25, tag_name: tag, name: "amp", body: nil,
                                html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/\(tag)")!,
                                draft: false, prerelease: true,
                                assets: [.init(name: "amp.ipa", browser_download_url: url)])
        XCTAssertEqual(update.download(animated: false), url)
        XCTAssertNil(update.download(animated: true))
        XCTAssertEqual(ReleaseChecker.result([update], installed: "v0.1.0-amp.24", animated: false), .available(update))
        XCTAssertEqual(ReleaseChecker.result([update], installed: tag, animated: false), .current)
        XCTAssertFalse(AppRelease.official(URL(string: "https://github.com/another/repo/releases/download/v1/amp.ipa")!))
        let stable = AppRelease(id: 296, tag_name: "v1.1.296", name: "amp v1.1.296", body: nil,
                                html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/v1.1.296")!,
                                draft: false, prerelease: false,
                                assets: [.init(name: "amp-v1.1.296.ipa", browser_download_url: URL(string: "https://github.com/SRJW/amp/releases/download/v1.1.296/amp-v1.1.296.ipa")!)])
        let preview = AppRelease(id: 297, tag_name: "v1.1.297", name: "amp v1.1.297", body: nil,
                                 html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/v1.1.297")!,
                                 draft: false, prerelease: true,
                                 assets: [.init(name: "amp-v1.1.297.ipa", browser_download_url: URL(string: "https://github.com/SRJW/amp/releases/download/v1.1.297/amp-v1.1.297.ipa")!)])
        XCTAssertEqual(ReleaseChecker.result([preview, stable], installed: "v1.1.291", animated: false), .available(stable))
        XCTAssertEqual(ReleaseChecker.result([preview, stable], installed: "v1.1.296", animated: false), .current)
    }

    private func release(_ tag: String, draft: Bool = false) -> AppRelease {
        AppRelease(id: 1, tag_name: tag, name: tag, body: "Notes",
                   html_url: URL(string: "https://github.com/SRJW/amp/releases/tag/\(tag)")!, draft: draft, prerelease: true,
                   assets: ["static", "animated"].map { name in
                       AppRelease.Asset(name: "Amp-\(tag)-\(name).ipa", browser_download_url: URL(string: "https://github.com/SRJW/amp/releases/download/\(tag)/Amp-\(tag)-\(name).ipa")!)
                   })
    }
}

private actor ReleaseHTTP: HTTPClient {
    let status: Int
    let payload: Data
    private(set) var count = 0
    init(status: Int, payload: Data) { self.status = status; self.payload = payload }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        count += 1
        return (payload, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Retry-After": "120"])!)
    }
}

private actor ChangingUpdateHTTP: HTTPClient {
    var payload: Data
    var cancelFirst: Bool
    private(set) var count = 0
    init(payload: Data, cancelFirst: Bool = false) { self.payload = payload; self.cancelFirst = cancelFirst }
    func replace(_ data: Data) { payload = data }
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        count += 1
        if cancelFirst { cancelFirst = false; throw URLError(.cancelled) }
        return (payload, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

private actor DeferredUpdateHTTP: HTTPClient {
    private var response: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var started: CheckedContinuation<Void, Never>?
    private var url: URL?
    func get(_ url: URL, headers: [String: String]) async throws -> (Data, HTTPURLResponse) {
        self.url = url
        return try await withCheckedThrowingContinuation { continuation in
            response = continuation
            started?.resume(); started = nil
        }
    }
    func waitForRequest() async {
        if response != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func respond(_ data: Data) {
        guard let url, let response else { preconditionFailure("No pending release request") }
        self.response = nil
        response.resume(returning: (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!))
    }
}
