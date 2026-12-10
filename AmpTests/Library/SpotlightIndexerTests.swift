@testable import Amp
import XCTest

final class SpotlightIndexerTests: XCTestCase {
    func testTargetRoundTripsSongAlbumAndArtistIdentifiers() {
        XCTAssertEqual(SpotlightTarget(identifier: SpotlightTarget.song(42).identifier), .song(42))
        XCTAssertEqual(SpotlightTarget(identifier: SpotlightTarget.album(109).identifier), .album(109))
        XCTAssertEqual(SpotlightTarget(identifier: SpotlightTarget.artist(7).identifier), .artist(7))
        XCTAssertNil(SpotlightTarget(identifier: "amp.playlist.5"))
        XCTAssertNil(SpotlightTarget(identifier: "amp.song.abc"))
        XCTAssertNil(SpotlightTarget(identifier: "other.song.1"))
    }

    func testLaunchGateHoldsUntilRestoredAndConsumesOnce() {
        var gate = SpotlightLaunchGate()
        gate.request(.target(.song(99)))
        XCTAssertNil(gate.take(restored: false))
        XCTAssertEqual(gate.take(restored: true), .target(.song(99)))
        XCTAssertNil(gate.take(restored: true))
    }

    func testIndexDiffFindsOnlyRemovedAndChangedItems() {
        let previous = [
            "amp.song.1": "sig1",
            "amp.song.2": "sig2",
            "amp.album.10": "alb10",
        ]
        let desired = [
            "amp.song.1": "sig1",         // unchanged
            "amp.song.2": "sig2-edited",  // changed
            "amp.song.3": "sig3",         // added
        ]
        let diff = SpotlightIndexDiff.compute(previous: previous, desired: desired)
        XCTAssertEqual(diff.removedIdentifiers, ["amp.album.10"])
        XCTAssertEqual(diff.changedIdentifiers, ["amp.song.2", "amp.song.3"])
    }

    func testSongSpecIncludesFilenameStemAndDeduplicatesKeywords() {
        let song = Song(
            id: 5,
            title: "Goodiez",
            artist: "Jauz",
            album: "Goodiez",
            artistId: 1,
            albumId: 2,
            durationMs: 245_000,
            path: "Jauz - Goodiez.m4a",
            trackNumber: 1,
            genre: "Bass House"
        )
        let spec = SpotlightEntrySpec.song(song, artworkRevision: 3)
        XCTAssertEqual(spec.identifier, "amp.song.5")
        XCTAssertEqual(spec.subtitle, "Jauz · Goodiez")
        XCTAssertTrue(spec.keywords.contains("Jauz - Goodiez"))
        XCTAssertTrue(spec.keywords.contains("Bass House"))
        // "Goodiez" appears in title and album; only kept once.
        XCTAssertEqual(spec.keywords.filter { $0.caseInsensitiveCompare("Goodiez") == .orderedSame }.count, 1)
    }
}
