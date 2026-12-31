import Darwin
import Foundation

/// Watches the app's music folder (and its subdirectories) via kernel VNODE events so files added
/// through USB (e.g. TUPAQ), Files, AirDrop, or Finder appear immediately without pull-to-refresh.
final class MusicFolderWatcher: @unchecked Sendable {
    private static let maxWatchedDirectories = 512
    private static let debounceInterval: DispatchTimeInterval = .milliseconds(75)
    private static let settleFollowUpInterval: DispatchTimeInterval = .milliseconds(450)
    private static let maxSettleChecks = 3

    private let folder: URL
    private let onDirectoriesChanged: @Sendable ([URL]) -> Void
    private let queue = DispatchQueue(label: "amp.music.folder.watcher", qos: .utility)

    private var sources: [String: DispatchSourceFileSystemObject] = [:]
    private var dirtyDirectories: Set<String> = []
    private var debounceWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var settleRetriesRemaining = 0
    private var lastRecentFileSnapshot: [String: (size: Int, modified: Date)] = [:]
    private var isRunning = false

    convenience init(folder: URL = LibraryPaths.musicFolder, onChange: @escaping @Sendable () -> Void) {
        self.init(folder: folder) { _ in onChange() }
    }

    init(folder: URL = LibraryPaths.musicFolder, onDirectoriesChanged: @escaping @Sendable ([URL]) -> Void) {
        self.folder = folder
        self.onDirectoriesChanged = onDirectoriesChanged
    }

    deinit {
        stop()
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            _ = self.refreshWatchedDirectoriesLocked()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.debounceWork?.cancel()
            self.debounceWork = nil
            self.settleWork?.cancel()
            self.settleWork = nil
            self.dirtyDirectories.removeAll()
            self.settleRetriesRemaining = 0
            self.lastRecentFileSnapshot.removeAll()
            for source in self.sources.values {
                source.cancel()
            }
            self.sources.removeAll()
        }
    }

    @discardableResult
    private func refreshWatchedDirectoriesLocked() -> [String] {
        guard isRunning else { return [] }
        let directories = collectDirectories()
        let desired = Set(directories)

        for (path, source) in sources where !desired.contains(path) {
            source.cancel()
            sources.removeValue(forKey: path)
        }

        var newlyAdded: [String] = []
        for path in directories where sources[path] == nil {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .rename, .delete, .attrib],
                queue: queue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleChangeLocked(directoryPath: path)
            }
            source.setCancelHandler {
                close(fd)
            }
            sources[path] = source
            source.resume()
            newlyAdded.append(path)
        }
        return newlyAdded
    }

    private func scheduleChangeLocked(directoryPath: String) {
        guard isRunning else { return }
        dirtyDirectories.insert(directoryPath)
        // Immediately attach watchers to any newly created album/artist subdirectories before files land inside them.
        let addedDirectories = refreshWatchedDirectoriesLocked()
        for added in addedDirectories {
            dirtyDirectories.insert(added)
        }
        settleRetriesRemaining = Self.maxSettleChecks
        lastRecentFileSnapshot.removeAll()
        debounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            let addedOnFire = self.refreshWatchedDirectoriesLocked()
            for added in addedOnFire {
                self.dirtyDirectories.insert(added)
            }
            let urls = self.drainDirtyDirectoryURLsLocked()
            self.onDirectoriesChanged(urls)
            self.scheduleSettleCheckIfNeededLocked(candidates: urls)
        }
        debounceWork = work
        queue.asyncAfter(deadline: .now() + Self.debounceInterval, execute: work)
    }

    private func drainDirtyDirectoryURLsLocked() -> [URL] {
        let sorted = dirtyDirectories.sorted()
        dirtyDirectories.removeAll()
        if sorted.isEmpty { return [folder] }
        return sorted.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// If a large file (e.g. FLAC/ALAC via USB/Files/AirDrop) was still being written when the
    /// directory event fired, run lightweight follow-up checks only while sizes/timestamps change.
    private func scheduleSettleCheckIfNeededLocked(candidates: [URL]) {
        settleWork?.cancel()
        guard settleRetriesRemaining > 0, !candidates.isEmpty, hasActivelyChangingFileLocked(in: candidates) else { return }
        settleRetriesRemaining -= 1
        let followUp = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            let added = self.refreshWatchedDirectoriesLocked()
            var urls = candidates
            for path in added {
                urls.append(URL(fileURLWithPath: path, isDirectory: true))
            }
            self.onDirectoriesChanged(urls)
            self.scheduleSettleCheckIfNeededLocked(candidates: urls)
        }
        settleWork = followUp
        queue.asyncAfter(deadline: .now() + Self.settleFollowUpInterval, execute: followUp)
    }

    private func hasActivelyChangingFileLocked(in directories: [URL]) -> Bool {
        let cutoff = Date().addingTimeInterval(-2.0)
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        var snapshot: [String: (size: Int, modified: Date)] = [:]
        var hasZeroByte = false
        for dir in directories {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in children where LibraryScanner.audioExtensions.contains(url.pathExtension.lowercased()) {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let size = values.fileSize ?? 0
                if size == 0 { hasZeroByte = true }
                if let modified = values.contentModificationDate, modified > cutoff {
                    snapshot[url.path] = (size, modified)
                }
            }
        }
        let changed = snapshot.contains { path, info in
            guard let prev = lastRecentFileSnapshot[path] else { return true }
            return prev.size != info.size || prev.modified != info.modified
        }
        lastRecentFileSnapshot = snapshot
        return hasZeroByte || changed
    }

    private func collectDirectories() -> [String] {
        var result: [String] = [folder.path]
        let keys: [URLResourceKey] = [.isDirectoryKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return result }

        // Prefer shallower directories first if a library has more subdirectories than the cap.
        var subdirectories: [(path: String, depth: Int)] = []
        let rootDepth = folder.pathComponents.count
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isDirectory == true else { continue }
            subdirectories.append((url.path, max(0, url.pathComponents.count - rootDepth)))
        }
        subdirectories.sort { a, b in
            if a.depth != b.depth { return a.depth < b.depth }
            return a.path < b.path
        }
        for entry in subdirectories.prefix(Self.maxWatchedDirectories - 1) {
            result.append(entry.path)
        }
        return result
    }
}
