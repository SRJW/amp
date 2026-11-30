import CryptoKit
import Foundation
import XCTest
@testable import Amp

final class StartupStabilityTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testUpgradeScanDoesNotReadExistingTrackBytesToBootstrapIdentities() throws {
        let folder = try folder(), database = try LibraryDatabase.inMemory()
        let file = folder.appendingPathComponent("existing.mp3")
        try TagFixtures.mp3(v4: true).write(to: file)
        _ = try LibraryScanner(database: database, folder: folder).scan()
        let song = try XCTUnwrap(database.allSongs().first)
        try database.setFavorite(songId: song.id, true)
        let playlist = try database.createPlaylist(name: "Preserve", songIds: [song.id])
        try database.db.execute("DELETE FROM song_file_identity")

        // A sparse 1 GB track represents a large existing library without using 1 GB of test RAM.
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: 1024 * 1024 * 1024)
        try writer.close()
        let attributes = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let modified = Int64(try XCTUnwrap(attributes.contentModificationDate).timeIntervalSince1970 * 1000)
        try database.db.execute("UPDATE songs SET file_size = ?, date_modified = ?, codec = 'MP3' WHERE id = ?",
                                [Int64(try XCTUnwrap(attributes.fileSize)), modified, song.id])
        let scanner = LibraryScanner(database: database, folder: folder, fingerprint: { _ in
            XCTFail("Opening an upgraded library must not read the contents of its existing tracks")
            throw CocoaError(.fileReadUnknown)
        })
        for _ in 0..<2 {
            let summary = try scanner.scan()
            XCTAssertEqual(summary.upserted, 0)
            XCTAssertEqual(try database.allSongs().map(\.id), [song.id])
            XCTAssertTrue(try XCTUnwrap(database.song(id: song.id)).isFavorite)
            XCTAssertEqual(try database.playlistEntries(playlist).map(\.song.id), [song.id])
        }
        XCTAssertTrue(try database.db.query("SELECT song_id FROM song_file_identity") { $0.int64("song_id") }.isEmpty,
                      "Live legacy IDs must not become tombstones that force hashing on the next launch")
    }

    func testExplicitRescanBuildsLegacyFingerprintAndLaterMoveKeepsIdentity() throws {
        let folder = try folder(), database = try LibraryDatabase.inMemory()
        let file = folder.appendingPathComponent("before.mp3")
        try TagFixtures.mp3(v4: true).write(to: file)
        let scanner = LibraryScanner(database: database, folder: folder)
        _ = try scanner.scan()
        let id = try XCTUnwrap(database.allSongs().first?.id)
        try database.db.execute("DELETE FROM song_file_identity")
        _ = try scanner.scan(forceRewrite: true)
        XCTAssertEqual(try database.db.query("SELECT fingerprint FROM song_file_identity WHERE song_id = ?", [id]) { $0.string("fingerprint") },
                       [try AudioFileFingerprint.digest(file)])
        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("after.mp3"))
        _ = try scanner.scan()
        XCTAssertEqual(try database.allSongs().first?.id, id)
    }

    func testStreamingDigestIncludesBytesPastTheFirstBuffer() throws {
        let file = try folder().appendingPathComponent("bytes")
        var bytes = Data(repeating: 0x27, count: 800_000)
        bytes[bytes.count - 1] = 0xAB
        try bytes.write(to: file)
        XCTAssertEqual(try AudioFileFingerprint.digest(file),
                       SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
}
