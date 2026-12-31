import Foundation
import AVFoundation
import XCTest
import SwiftUI
@testable import Amp

final class AuditReliabilityTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testMoveKeepsIdentityFavoritesPlaylistStatsAndBookmarks() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let old = dir.appendingPathComponent("one.mp3")
        try TagFixtures.mp3(v4: true).write(to: old)
        let scanner = LibraryScanner(database: database, folder: dir)
        _ = try scanner.scan()
        let song = try XCTUnwrap(database.allSongs().first)
        try database.setFavorite(songId: song.id, true)
        let playlist = try database.createPlaylist(name: "Keep", songIds: [song.id])
        _ = try database.addBookmark(songId: song.id, positionMs: 1500)
        try database.recordPlay(songId: song.id)
        try FileManager.default.moveItem(at: old, to: dir.appendingPathComponent("renamed.mp3"))
        _ = try scanner.scan()
        let moved = try XCTUnwrap(database.allSongs().first)
        XCTAssertEqual(moved.id, song.id)
        XCTAssertEqual(moved.path, "renamed.mp3")
        XCTAssertTrue(moved.isFavorite)
        XCTAssertEqual(try database.playlistEntries(playlist).map(\.song.id), [song.id])
        XCTAssertEqual(try database.bookmarks(songId: moved.id).count, 1)
        XCTAssertEqual(try database.db.query("SELECT play_count FROM listening_stats WHERE song_id = ?", [moved.id]) { $0.int("play_count") }, [1])
        // A different new file at the old location must not collide with the retained ID.
        try TagFixtures.flac().write(to: old)
        _ = try scanner.scan()
        XCTAssertEqual(try database.allSongs().count, 2)
        XCTAssertEqual(try database.song(id: song.id)?.path, "renamed.mp3")
    }

    func testAmbiguousDuplicateMovesNeverAssignFavoriteToAnArbitraryCopy() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let bytes = TagFixtures.mp3(v4: true)
        for name in ["a.mp3", "b.mp3"] { try bytes.write(to: dir.appendingPathComponent(name)) }
        let scanner = LibraryScanner(database: database, folder: dir)
        _ = try scanner.scan()
        let old = try database.allSongs()
        try database.setFavorite(songId: old[0].id, true)
        for (a, b) in [("a.mp3", "c.mp3"), ("b.mp3", "d.mp3")] {
            try FileManager.default.moveItem(at: dir.appendingPathComponent(a), to: dir.appendingPathComponent(b))
        }
        _ = try scanner.scan()
        XCTAssertTrue(Set(try database.allSongs().map(\.id)).isDisjoint(with: Set(old.map(\.id))))
        XCTAssertTrue(try database.favoriteSongs().isEmpty)
    }

    func testMissingFolderAbortsWithoutRemovingTheExistingIndexButEmptyFolderIsValid() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let file = dir.appendingPathComponent("one.mp3")
        try TagFixtures.mp3(v4: true).write(to: file)
        let scanner = LibraryScanner(database: database, folder: dir)
        _ = try scanner.scan()
        let broken = LibraryScanner(database: database, folder: dir.appendingPathComponent("missing"))
        XCTAssertThrowsError(try broken.scan())
        XCTAssertEqual(try database.allSongs().count, 1)
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(try scanner.scan().removed, 1)
    }

    @MainActor
    func testCorruptJSONIsPreservedBeforeReplacement() throws {
        let dir = try folder(), url = dir.appendingPathComponent("settings.json")
        let invalid = Data("{broken".utf8)
        try invalid.write(to: url)
        let store = JSONStore<[String: Int]>(name: "settings.json", folder: dir)
        XCTAssertNil(store.load())
        XCTAssertNotNil(PersistenceHealth.shared.problems[url.path])
        XCTAssertTrue(store.saveNow(["volume": 7]))
        XCTAssertEqual(store.load(), ["volume": 7])
        let backup = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first { $0.lastPathComponent.hasPrefix("settings.json.recovery-") })
        XCTAssertEqual(try Data(contentsOf: backup), invalid)
        XCTAssertNil(PersistenceHealth.shared.problems[url.path])
    }

    @MainActor
    func testFailedJSONWriteIsVisibleAndCanRetryTheLatestValue() throws {
        let base = try folder(), dir = base.appendingPathComponent("not-created")
        let store = JSONStore<[String: Int]>(name: "state.json", folder: dir)
        let key = dir.appendingPathComponent("state.json").path
        defer { PersistenceHealth.shared.resolved(key) }
        XCTAssertFalse(store.saveNow(["n": 1]))
        XCTAssertNotNil(PersistenceHealth.shared.problems[key])
        XCTAssertFalse(store.saveNow(["n": 2]))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        PersistenceHealth.shared.retryWrites()
        XCTAssertEqual(store.load(), ["n": 2])
        XCTAssertNil(PersistenceHealth.shared.problems[key])
    }

    @MainActor
    func testNativeTypographyAccommodatesAccessibilityAndRespectsDesign() {
        let normal = NativeTypography()
        let large = NativeTypography(bold: true, sizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(large.songHeight(details: true), normal.songHeight(details: true))
        XCTAssertGreaterThan(large.gridTextHeight, normal.gridTextHeight)
        XCTAssertNotEqual(NativeTypography(typeface: .rounded).font(16).fontName, normal.font(16).fontName)
        XCTAssertNotEqual(NativeTypography(bold: true).font(16).fontName, normal.font(16).fontName)
    }

    @MainActor
    func testNonAlphabeticalOrdersDoNotProduceJumpAnchors() {
        let songs = ["Zulu", "Alpha", "Zebra", "Beta"].enumerated().map { index, title in
            Song(id: Int64(index + 1), title: title, artist: "Artist", album: "Album", durationMs: 1000,
                 path: "\(index).mp3", dateModified: Int64(index * 100))
        }
        for sort in [LibrarySort.recentlyAdded, .recentlyPlayed, .mostPlayed, .newestYear, .oldestYear] {
            let cached = LibraryStore.buildCachedAllSongs(songs: songs, facts: [:], albumsById: [:], albumCoverSong: [:], sort: sort)
            XCTAssertEqual(cached.songs.count, 4)
            XCTAssertTrue(cached.anchors.isEmpty, "No letter index should imply sections in \(sort)")
        }
        let descending = LibraryStore.buildCachedAllSongs(songs: songs, facts: [:], albumsById: [:], albumCoverSong: [:], sort: .titleDescending)
        XCTAssertEqual(descending.songs.first?.title, "Zulu")
        XCTAssertEqual(descending.anchors["Z"], 0)
        XCTAssertEqual(descending.anchors["A"], 3)
    }

    @MainActor
    func testEndOfTrackTimerStopsBeforeQueueOrRepeatCanAdvance() async throws {
        let dir = try folder()
        let persistence = JSONStore<PersistedPlaybackState>(name: "queue.json", folder: dir)
        let player = PlayerController(database: try LibraryDatabase.inMemory(), transitions: TransitionSettingsStore(), persistence: persistence)
        for _ in 0..<100 {
            if player.restoreFinished { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(player.restoreFinished)
        player.addToQueue(Song(id: 1, title: "A", artist: "Artist", album: "Album", durationMs: 10000, path: "a.mp3"))
        player.addToQueue(Song(id: 2, title: "B", artist: "Artist", album: "Album", durationMs: 10000, path: "b.mp3"))
        player.setRepeatMode(.all)
        player.setSleepTimerEndOfTrack()
        XCTAssertTrue(player.sleepTimerEndOfTrack)
        let first = try XCTUnwrap(player.state.currentEntry?.id)
        player.engine.onEntryFinished?(UUID()) // Stale completions cannot consume the timer.
        XCTAssertTrue(player.sleepTimerEndOfTrack)
        player.engine.onEntryFinished?(first)
        XCTAssertFalse(player.sleepTimerActive)
        XCTAssertEqual(player.state.currentSong?.id, 1)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.engine.isReady, "This state-only test must not start audio")
    }

    func testDatabaseOpenFailurePreservesTheOriginalFile() throws {
        let dir = try folder(), url = dir.appendingPathComponent("library.sqlite")
        let original = Data("not a SQLite database".utf8)
        try original.write(to: url)
        XCTAssertThrowsError(try LibraryDatabase(db: SQLiteDatabase(path: url.path)))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor
    func testUnreadableTrackRecoveryPreservesPauseAndReportsTheFile() async throws {
        let dir = try folder()
        let name = "audit-\(UUID().uuidString).caf"
        let missing = "missing-\(UUID().uuidString).caf"
        let url = LibraryPaths.musicFolder.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<2 {
            for frame in 0..<Int(buffer.frameLength) { buffer.floatChannelData![channel][frame] = 0 }
        }
        do {
            let output = try AVAudioFile(forWriting: url, settings: format.settings)
            try output.write(from: buffer)
        }
        let player = PlayerController(database: try LibraryDatabase.inMemory(), transitions: TransitionSettingsStore(),
            persistence: JSONStore<PersistedPlaybackState>(name: "queue.json", folder: dir))
        defer { player.pause(); player.engine.stopAll() }
        for _ in 0..<100 {
            if player.restoreFinished { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try AVAudioSession.sharedInstance().setActive(true)
        await player.engine.setUp()
        player.addToQueue(Song(id: 1, title: "Broken", artist: "Artist", album: "Album", durationMs: 1000, path: missing))
        player.addToQueue(Song(id: 2, title: "Good", artist: "Artist", album: "Album", durationMs: 1000, path: name))
        player.seek(to: 500)
        XCTAssertEqual(player.state.currentSong?.id, 2)
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.engine.isPlaying)
        XCTAssertTrue(player.playbackError?.contains(missing) == true)
    }

    @MainActor
    func testCatalogRefreshUpdatesEveryQueueOccurrenceWithoutChangingEntryIdentity() throws {
        let dir = try folder()
        let player = PlayerController(database: try LibraryDatabase.inMemory(), transitions: TransitionSettingsStore(),
            persistence: JSONStore<PersistedPlaybackState>(name: "queue.json", folder: dir))
        var song = Song(id: 1, title: "Before", artist: "Artist", album: "Album", durationMs: 1000, path: "before.caf")
        player.addToQueue(song)
        player.addToQueue(song)
        let ids = player.state.queue.map(\.id)
        song.path = "moved/after.caf"
        song.title = "After"
        player.refreshLibrarySongs([song])
        XCTAssertEqual(player.state.queue.map(\.id), ids)
        XCTAssertEqual(player.state.queue.map { $0.song.path }, [song.path, song.path])
        XCTAssertEqual(player.state.currentSong?.title, "After")
        XCTAssertFalse(player.state.isPlaying)
        XCTAssertFalse(player.engine.isReady)
    }

    @MainActor
    func testBackgroundArtworkInvalidationNotifiesUIOnTheMainThread() async {
        let path = "/audit/\(UUID().uuidString)"
        let event = expectation(description: "Artwork invalidation delivered")
        let observer = NotificationCenter.default.addObserver(forName: ArtworkLoader.didChange, object: nil, queue: nil) { note in
            guard note.object as? String == path else { return }
            XCTAssertTrue(Thread.isMainThread)
            event.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        await Task.detached { ArtworkLoader.shared.forget(path: path) }.value
        await fulfillment(of: [event], timeout: 3)
    }

    func testDifferentFileAtADeletedPathNeverInheritsOrphanedPlaylistOrBookmarks() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let url = dir.appendingPathComponent("one.mp3")
        try TagFixtures.mp3(v4: true).write(to: url)
        let scanner = LibraryScanner(database: database, folder: dir)
        _ = try scanner.scan()
        let old = try XCTUnwrap(database.allSongs().first)
        let playlist = try database.createPlaylist(name: "Keep original", songIds: [old.id])
        _ = try database.addBookmark(songId: old.id, positionMs: 100)
        try FileManager.default.removeItem(at: url)
        _ = try scanner.scan()
        try TagFixtures.flac().write(to: url)
        _ = try scanner.scan()
        let replacement = try XCTUnwrap(database.allSongs().first)
        XCTAssertNotEqual(replacement.id, old.id)
        XCTAssertTrue(try database.playlistEntries(playlist).isEmpty)
        XCTAssertTrue(try database.bookmarks(songId: replacement.id).isEmpty)
        XCTAssertEqual(try database.bookmarks(songId: old.id).count, 1)
    }

    func testLegacyOrphanReferenceCannotAttachToANewFileBeforeFingerprintBaseline() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let oldID = LibraryScanner.songId(forPath: "future.mp3")
        let playlist = try database.createPlaylist(name: "Legacy reference", songIds: [oldID])
        try TagFixtures.mp3(v4: true).write(to: dir.appendingPathComponent("future.mp3"))
        _ = try LibraryScanner(database: database, folder: dir).scan()
        XCTAssertNotEqual(try database.allSongs().first?.id, oldID)
        XCTAssertTrue(try database.playlistEntries(playlist).isEmpty)
    }

    func testIncrementalAudioImportPreservesCatalogAndIndexesNewTracks() throws {
        let dir = try folder(), database = try LibraryDatabase.inMemory()
        let first = dir.appendingPathComponent("existing.mp3")
        try TagFixtures.mp3(v4: true, title: "Existing Song", artist: "Artist A", album: "Album A").write(to: first)
        let scanner = LibraryScanner(database: database, folder: dir)
        _ = try scanner.scan()
        let existing = try XCTUnwrap(database.allSongs().first)
        try database.setFavorite(songId: existing.id, true)

        let second = dir.appendingPathComponent("added-1.mp3")
        let third = dir.appendingPathComponent("added-2.flac")
        try TagFixtures.mp3(v4: true, title: "Imported Song One", artist: "Artist B", album: "New EP").write(to: second)
        try TagFixtures.flac(title: "Imported Song Two", artist: "Artist B", album: "New EP").write(to: third)

        let result = try scanner.importAudioFiles([second, third])
        XCTAssertEqual(result.addedSongs, 2)
        XCTAssertEqual(result.summary.upserted, 3)

        let songs = try database.allSongs()
        XCTAssertEqual(songs.count, 3)
        XCTAssertEqual(songs.first(where: { $0.id == existing.id })?.isFavorite, true)
        XCTAssertTrue(songs.contains(where: { $0.title == "Imported Song One" }))
        XCTAssertTrue(songs.contains(where: { $0.title == "Imported Song Two" }))
        XCTAssertEqual(try database.allAlbums().count, 2)
    }
}
