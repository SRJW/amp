import Foundation
import Observation
import UIKit

/// Why a session is not running (nil: never started).
enum StopReason: Equatable {
    case user, noWifi, wifiLost, idleTimeout, sessionExpired, backgrounded
    case failedToStart(String)
}

enum TransferServerState: Equatable {
    case stopped(StopReason?)
    case starting
    /// Listening: only reported once the socket is really bound.
    case running(address: String, pairingUrl: String, pairingCode: String)
}

/// Animated UI stage matching reference transfer flow while staying true to amp's visual language.
enum TransferStage: Equatable {
    case waitingForComputer
    case computerConnected(paired: Bool)
    case receiving(receivedCount: Int, totalCount: Int, progress: Double, currentName: String?, coverURL: URL?)
    case completed(savedCount: Int, duplicateCount: Int, coverURLs: [URL], highlightTitle: String?, highlightSubtitle: String?)
}

/// One explicit Start/Stop session. It stays alive while Amp is foreground, including
/// when the user visits another app page. Backgrounding, Stop, a failed listener or sustained
/// network loss revokes credentials and cleans incomplete files. It never starts on its own.
@MainActor
@Observable
final class WifiTransferStore {
    private static let watchdogInterval: Duration = .seconds(15)
    /// Minimal settle window once uploads finish before indexing into Home & Library.
    private static let quietPeriod: Duration = .milliseconds(80)
    /// During large multi-file batches, surface newly saved tracks immediately without waiting for the entire batch.
    private static let liveBatchScanIntervalMs: Int64 = 500

    private(set) var state: TransferServerState = .stopped(nil)
    private(set) var items: [TransferItem] = []
    private(set) var stage: TransferStage = .waitingForComputer

    private let library: LibraryStore
    @ObservationIgnored private let addressProvider: () -> String?
    @ObservationIgnored private let preferredPort: UInt16
    @ObservationIgnored private let registry = TransferRegistry()
    @ObservationIgnored private let limits = TransferLimits(maxConcurrentUploads: 4, maxConnections: 16)
    @ObservationIgnored private var server: TransferServer?
    @ObservationIgnored private var startup: Task<Void, Never>?
    @ObservationIgnored private var session: TransferSession?
    @ObservationIgnored private var sink: FolderUploadSink?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var lastLiveScanMs: Int64 = 0
    @ObservationIgnored private let activity = ActivityClock()
    @ObservationIgnored private var isBrowserConnected = false
    @ObservationIgnored private var isBrowserPaired = false
    @ObservationIgnored private var batchDeclaredTotal = 0
    @ObservationIgnored private var batchStartItemIndex = 0
    @ObservationIgnored private var pendingSavedURLs: [URL] = []
    @ObservationIgnored private var batchCoverURLs: [URL] = []
    @ObservationIgnored private var latestHighlightTitle: String?
    @ObservationIgnored private var latestHighlightSubtitle: String?
    @ObservationIgnored private var latestBatchAddedCount = 0
    @ObservationIgnored private var isImportingBatch = false

    init(library: LibraryStore, addressProvider: @escaping () -> String? = wifiAddress,
         preferredPort: UInt16 = TransferServer.defaultPort) {
        self.library = library
        self.addressProvider = addressProvider
        self.preferredPort = preferredPort
        registry.onChange = { [weak self] items in
            Task { @MainActor in
                self?.itemsDidUpdate(items)
            }
        }
    }

    var counts: (saved: Int, duplicates: Int, failed: Int) {
        (items.filter { $0.status == .completed }.count, items.filter { $0.status == .duplicate }.count,
         items.filter { $0.status == .failed || $0.status == .cancelled }.count)
    }

    func start() {
        switch state {
        case .running, .starting: return
        case .stopped: break
        }
        guard let address = addressProvider() else {
            state = .stopped(.noWifi)
            return
        }
        state = .starting
        stage = .waitingForComputer
        isBrowserConnected = false
        isBrowserPaired = false
        batchDeclaredTotal = 0
        batchStartItemIndex = 0
        pendingSavedURLs.removeAll()
        batchCoverURLs.removeAll()
        latestHighlightTitle = nil
        latestHighlightSubtitle = nil
        latestBatchAddedCount = 0
        isImportingBatch = false

        let now = Self.now()
        let newSession = TransferSession.foreground(nowMs: now)
        let newSink = FolderUploadSink()
        registry.clear()
        let registry = registry
        let limits = limits
        let activity = activity
        let events = TransferEvents(
            onRequest: { activity.touch() },
            onBrowserConnected: { [weak self] paired in
                Task { @MainActor in self?.browserConnected(paired: paired) }
            },
            onBatchDeclared: { [weak self] total in
                Task { @MainActor in self?.batchDeclared(total) }
            },
            onUploadStarted: { activity.uploadStarted() },
            onUploadFinished: { activity.uploadFinished() },
            onFileSaved: {},
            onFileSavedURL: { [weak self] url in
                Task { @MainActor in self?.fileSaved(at: url) }
            }
        )
        let newServer = TransferServer(address: address, limits: limits) { hostPort in
            TransferRouter(session: newSession, hostPort: hostPort, sink: newSink, registry: registry, limits: limits, events: events)
        }
        newServer.onFailure = { [weak self, weak newServer] message in
            Task { @MainActor in
                guard let self, let newServer, self.server === newServer else { return }
                self.finish(.failedToStart(message))
            }
        }
        // Own the starting server/session as well as the running one, so Stop and backgrounding
        // can cancel startup. Identity checks prevent an old attempt from changing a new session.
        session = newSession
        server = newServer
        sink = newSink
        startup = Task {
            guard !Task.isCancelled, server === newServer else { return }
            newSink.cleanUpLeftovers()
            do {
                let port = try await newServer.start(preferredPort: preferredPort)
                guard !Task.isCancelled, server === newServer, state == .starting else {
                    newServer.stop()
                    return
                }
                startup = nil
                activity.touch()
                startWatchdog(newSession, address: address)
                UIApplication.shared.isIdleTimerDisabled = true
                let base = "http://\(address):\(port)"
                state = .running(address: base, pairingUrl: "\(base)/#t=\(newSession.token)", pairingCode: newSession.pairingCode)
            } catch {
                newServer.stop()
                guard server === newServer, state == .starting else { return }
                startup = nil
                finish(.failedToStart(error.localizedDescription))
            }
        }
    }

    func stop(_ reason: StopReason = .user) {
        if case .stopped = state { return }
        finish(reason)
    }

    func resetForMoreMusic() {
        batchStartItemIndex = items.count
        batchDeclaredTotal = 0
        pendingSavedURLs.removeAll()
        batchCoverURLs.removeAll()
        latestHighlightTitle = nil
        latestHighlightSubtitle = nil
        latestBatchAddedCount = 0
        stage = isBrowserConnected ? .computerConnected(paired: isBrowserPaired) : .waitingForComputer
    }

    private func finish(_ reason: StopReason) {
        startup?.cancel()
        startup = nil
        watchdog?.cancel()
        watchdog = nil
        session?.close()
        session = nil
        server?.stop()
        server = nil
        registry.cancelAllActive()
        sink?.cleanUpLeftovers()
        sink = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if refresh != nil {
            refresh?.cancel()
            refresh = nil
            let leftoverURLs = pendingSavedURLs
            pendingSavedURLs.removeAll()
            if !leftoverURLs.isEmpty {
                Task { _ = await library.importTransferredFiles(leftoverURLs) }
            }
        }
        state = .stopped(reason)
    }

    private func browserConnected(paired: Bool) {
        isBrowserConnected = true
        if paired { isBrowserPaired = true }
        switch stage {
        case .waitingForComputer, .computerConnected:
            stage = .computerConnected(paired: isBrowserPaired)
        case .receiving, .completed:
            break
        }
    }

    private func batchDeclared(_ total: Int) {
        guard total > batchDeclaredTotal else { return }
        batchDeclaredTotal = total
        updateReceivingStageIfActive()
    }

    private func itemsDidUpdate(_ updated: [TransferItem]) {
        items = updated
        let batchItems = Array(updated.dropFirst(min(batchStartItemIndex, updated.count)))
        guard !batchItems.isEmpty else { return }

        let allTerminal = batchItems.allSatisfy(\.status.isTerminal)
        let savedInBatch = batchItems.filter { $0.status == .completed }.count
        let dupInBatch = batchItems.filter { $0.status == .duplicate }.count

        if !allTerminal || activity.uploading > 0 || !pendingSavedURLs.isEmpty || isImportingBatch {
            updateReceivingStageIfActive()
        } else if savedInBatch == 0 && dupInBatch > 0 {
            stage = .completed(
                savedCount: 0,
                duplicateCount: dupInBatch,
                coverURLs: batchCoverURLs,
                highlightTitle: latestHighlightTitle,
                highlightSubtitle: latestHighlightSubtitle
            )
        }
    }

    private func updateReceivingStageIfActive() {
        let batchItems = Array(items.dropFirst(min(batchStartItemIndex, items.count)))
        guard !batchItems.isEmpty || batchDeclaredTotal > 0 else { return }
        let doneCount = batchItems.filter(\.status.isTerminal).count
        let totalCount = max(batchDeclaredTotal, batchItems.count, 1)
        let totalBytes = batchItems.reduce(Int64(0)) { $0 + max($1.sizeBytes, 1) }
        let receivedBytes = batchItems.reduce(Int64(0)) { sum, item in
            sum + (item.status.isTerminal ? max(item.sizeBytes, 1) : min(item.receivedBytes, max(item.sizeBytes, 1)))
        }
        let declaredScale = totalCount > batchItems.count && batchItems.count > 0
            ? Double(batchItems.count) / Double(totalCount)
            : 1.0
        let rawProgress = totalBytes > 0 ? (Double(receivedBytes) / Double(totalBytes)) * declaredScale : 0
        let activeItem = batchItems.last(where: { !$0.status.isTerminal }) ?? batchItems.last
        let cleanName = activeItem.map { ($0.name as NSString).deletingPathExtension }
        stage = .receiving(
            receivedCount: min(doneCount, totalCount),
            totalCount: totalCount,
            progress: min(max(rawProgress, 0.02), 1.0),
            currentName: cleanName,
            coverURL: batchCoverURLs.first
        )
    }

    private func fileSaved(at url: URL) {
        pendingSavedURLs.append(url)
        let now = Self.now()
        if now - lastLiveScanMs >= Self.liveBatchScanIntervalMs, !isImportingBatch {
            lastLiveScanMs = now
            let chunk = pendingSavedURLs
            pendingSavedURLs.removeAll()
            isImportingBatch = true
            Task {
                await ingestChunk(chunk, finalizeBatch: false)
            }
        }
        refresh?.cancel()
        let activity = activity
        refresh = Task {
            try? await Task.sleep(for: Self.quietPeriod)
            while !Task.isCancelled, activity.uploading > 0 { try? await Task.sleep(for: Self.quietPeriod) }
            while !Task.isCancelled, isImportingBatch { try? await Task.sleep(for: .milliseconds(25)) }
            if Task.isCancelled { return }
            refresh = nil
            lastLiveScanMs = Self.now()
            let remaining = pendingSavedURLs
            pendingSavedURLs.removeAll()
            await ingestChunk(remaining, finalizeBatch: true)
        }
    }

    private func ingestChunk(_ urls: [URL], finalizeBatch: Bool) async {
        if !urls.isEmpty {
            isImportingBatch = true
            let summary = await library.importTransferredFiles(urls)
            latestBatchAddedCount += summary.addedSongs
            for cover in summary.coverURLs where !batchCoverURLs.contains(cover) {
                batchCoverURLs.append(cover)
            }
            if latestHighlightTitle == nil {
                latestHighlightTitle = summary.highlightTitle
                latestHighlightSubtitle = summary.highlightSubtitle
            }
            isImportingBatch = false
        }
        guard finalizeBatch else {
            updateReceivingStageIfActive()
            return
        }
        let batchItems = Array(items.dropFirst(min(batchStartItemIndex, items.count)))
        let savedInBatch = max(latestBatchAddedCount, batchItems.filter { $0.status == .completed }.count)
        let dupInBatch = batchItems.filter { $0.status == .duplicate }.count
        if savedInBatch > 0 || dupInBatch > 0 {
            stage = .completed(
                savedCount: savedInBatch,
                duplicateCount: dupInBatch,
                coverURLs: batchCoverURLs,
                highlightTitle: latestHighlightTitle,
                highlightSubtitle: latestHighlightSubtitle
            )
        }
    }

    private func startWatchdog(_ current: TransferSession, address: String) {
        watchdog = Task {
            var network = TransferNetworkContinuity()
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.watchdogInterval)
                if Task.isCancelled { return }
                let now = Self.now()
                if !current.isOpen(now) {
                    stop(.sessionExpired)
                } else if network.shouldStop(address: addressProvider(), expected: address) {
                    stop(.wifiLost)
                }
            }
        }
    }

    private static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// A transient interface lookup must not close healthy uploads. A sustained address change
/// needs a fresh session/address, and is reported after three watchdog observations.
struct TransferNetworkContinuity {
    private var mismatches = 0
    mutating func shouldStop(address: String?, expected: String) -> Bool {
        mismatches = address == expected ? 0 : mismatches + 1
        return mismatches >= 3
    }
}

/// Request activity and running uploads, updated from the server's threads.
private final class ActivityClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Int64 = 0
    private var active = 0

    var lastActivity: Int64 { lock.withLock { last } }
    var uploading: Int { lock.withLock { active } }

    func touch() { lock.withLock { last = Int64(Date().timeIntervalSince1970 * 1000) } }
    func uploadStarted() { lock.withLock { active += 1 } }
    func uploadFinished() { lock.withLock { active -= 1 } }
}
