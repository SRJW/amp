import SwiftUI
import UIKit
import XCTest
@testable import Amp

final class LibraryCategoryTests: XCTestCase {
    func testHidingDoesNotLoseSavedOrderAndHiddenSectionsCanBeRestored() {
        let order = "albums,songs,playlists"
        let hidden = "albums,radio,albums,retired"
        XCTAssertEqual(LibraryCategory.hidden(hidden), [.albums, .radio])
        let visible = LibraryCategory.visible(order: order, hidden: hidden)
        XCTAssertEqual(Array(visible.prefix(2)), [.songs, .playlists])
        XCTAssertFalse(visible.contains(.albums))
        XCTAssertFalse(visible.contains(.radio))
        XCTAssertEqual(LibraryCategory.visible(order: order, hidden: "").first, .albums)
        let allHidden = LibraryCategory.allCases.map(\.rawValue).joined(separator: ",")
        XCTAssertTrue(LibraryCategory.visible(order: order, hidden: allHidden).isEmpty)
    }

    func testOldCategoryOrderRetainsEveryCategoryExactlyOnce() {
        let migrated = LibraryCategory.ordered("playlists,favorites,artists,songs,vybe,songs")
        XCTAssertEqual(Array(migrated.prefix(4)), [.playlists, .favorites, .artists, .songs])
        XCTAssertEqual(Set(migrated), Set(LibraryCategory.allCases))
        XCTAssertEqual(migrated.count, LibraryCategory.allCases.count)
    }

    func testAlphabetHandlesAccentsNumbersAndCurrentFilteredOrder() {
        let songs = [Song(id: 1, title: "Álbum", artist: "A", album: "B", durationMs: 1, path: "1.m4a"),
                     Song(id: 2, title: "Árbol", artist: "A", album: "B", durationMs: 1, path: "2.m4a"),
                     Song(id: 3, title: "3005", artist: "A", album: "B", durationMs: 1, path: "3.m4a")]
        XCTAssertEqual(SongAlphabet.anchors(songs), ["A": 1, "#": 3])
        XCTAssertEqual(SongAlphabet.anchors(Array(songs.reversed())), ["A": 2, "#": 3])
        XCTAssertEqual(SongAlphabet.anchors([songs[1]]), ["A": 2])
    }

    func testEmptyAlphabetLettersResolveToPopulatedGroupsIncludingTheEnds() {
        let anchors: [String: Int64] = ["H": 1, "Y": 2, "Z": 3]
        XCTAssertEqual(SongAlphabet.letters.first, "A", "Apple Music alphabet rail starts at A and ends at #")
        XCTAssertEqual(SongAlphabet.letters.last, "#")
        XCTAssertEqual(SongAlphabet.visibleLetters(for: anchors), ["H", "Y", "Z"])
        XCTAssertEqual(SongAlphabet.target(for: "A", anchors: anchors), 1)
        XCTAssertEqual(SongAlphabet.target(for: "M", anchors: anchors), 2)
        XCTAssertEqual(SongAlphabet.target(for: "Z", anchors: anchors), 3)
        XCTAssertEqual(SongAlphabet.target(for: "#", anchors: anchors), 3)
        XCTAssertNil(SongAlphabet.target(for: "A", anchors: [:]))
        XCTAssertNil(SongAlphabet.target(for: "?", anchors: anchors))
    }

    func testAdditionalSearchTypesRespectFolderPathsAndAlbumArtists() {
        let song = Song(id: 1, title: "Track", artist: "Guest", album: "Record", durationMs: 1, path: "Colección/track.m4a")
        let artist = Artist(id: 9, name: "Álvaro", songCount: 1, albumCount: 1)
        let playlist = Playlist(id: 2, name: "Colección", songCount: 1)
        let folders = LibrarySearchExtras.matching("coleccion", songs: [song], albumArtists: [artist], playlists: [playlist])
        XCTAssertEqual(folders.folders, ["Colección"])
        XCTAssertEqual(folders.playlists.map(\.id), [2])
        XCTAssertTrue(folders.albumArtists.isEmpty)
        let artists = LibrarySearchExtras.matching("alvaro", songs: [song], albumArtists: [artist], playlists: [playlist])
        XCTAssertEqual(artists.albumArtists.map(\.id), [9])
    }

    func testAlphabetAndSongsKeepNumericGroupLastInBothDirections() {
        let titles = ["10 Miles", "Zebra", "2 Steps", "Álbum", "Bravo"]
        let songs = titles.enumerated().map { index, title in
            Song(id: Int64(index + 1), title: title, artist: "Artist", album: "Album", durationMs: 1, path: "\(index).m4a")
        }
        let ascending = SongBrowseRequest(songs: songs, facts: [:], query: "", sort: .title).results()
        let descending = SongBrowseRequest(songs: songs, facts: [:], query: "", sort: .titleDescending).results()
        XCTAssertEqual(ascending.map(\.title), ["Álbum", "Bravo", "Zebra", "2 Steps", "10 Miles"])
        XCTAssertEqual(descending.map(\.title), ["Zebra", "Bravo", "Álbum", "10 Miles", "2 Steps"])
        let anchors = SongAlphabet.indexAnchors(ascending, title: \.title)
        XCTAssertEqual(SongAlphabet.visibleLetters(for: anchors), ["A", "B", "Z", "#"])
        XCTAssertEqual(SongAlphabet.visibleLetters(for: anchors, reversed: true), ["Z", "B", "A", "#"])
        XCTAssertEqual(anchors["#"], 3)
    }

    @MainActor func testAlphabetRailStaysUnderFingerUntilScrubbingEnds() {
        let handle = NativeScrollHandle()
        handle.updateHeaderBottom(240)
        handle.beginScrubbing()
        // Jumping to a letter hides the header; subsequent updates must not move the rail.
        handle.updateHeaderBottom(60)
        handle.updateHeaderBottom(40)
        XCTAssertEqual(handle.visibleHeaderBottom, 240)
        handle.endScrubbing()
        XCTAssertEqual(handle.visibleHeaderBottom, 40)
        handle.updateHeaderBottom(120)
        XCTAssertEqual(handle.visibleHeaderBottom, 120)
        handle.endScrubbing()
        XCTAssertEqual(handle.visibleHeaderBottom, 120)
    }

    func testAlbumArtistsComeFromTheirRelationshipNotTheTrackCredit() throws {
        let database = try LibraryDatabase.inMemory()
        try database.db.execute("INSERT INTO album_artist_cross_ref (album_id, artist_id, position) VALUES (10, 9, 0), (11, 9, 0), (12, 8, 0)")
        XCTAssertEqual(try database.albumArtistAlbumIDs(), [9: Set([10, 11]), 8: Set([12])])
    }

    func testArtworkLoaderDiskCacheAndRevisionInvalidation() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("amp-art-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("cover.png")
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64))
        let png = renderer.pngData { ctx in
            UIColor.systemIndigo.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        try png.write(to: file)

        let loader = ArtworkLoader.shared
        let initialRev = loader.revision(for: file.path)
        let first = await loader.image(atPath: file.path, maxPixels: 144)
        XCTAssertNotNil(first)
        XCTAssertNotNil(loader.cachedImage(atPath: file.path, maxPixels: 144))

        loader.clearMemoryCache()
        XCTAssertNil(loader.cachedImage(atPath: file.path, maxPixels: 144))
        let fromDisk = await loader.image(atPath: file.path, maxPixels: 144)
        XCTAssertNotNil(fromDisk)

        loader.forget(path: file.path)
        XCTAssertEqual(loader.revision(for: file.path), initialRev + 1)
    }

    @MainActor func testSongAlphabetIndexAnchorsAndNegativeHashIDsInMenuAndThumbnails() {
        let negAlbumId: Int64 = -4_821_992_011
        let negArtistId: Int64 = -9_123_456_789
        let s1 = Song(id: 1, title: "  624 part1", artist: "fat jon", album: "departure", artistId: negArtistId, albumId: negAlbumId, durationMs: 180_000, path: "1.m4a")
        let s2 = Song(id: 2, title: "Álbum", artist: "fat jon", album: "departure", artistId: negArtistId, albumId: negAlbumId, durationMs: 180_000, path: "2.m4a")
        let s3 = Song(id: 3, title: "zebra", artist: "Z", album: "Z", artistId: 5, albumId: 6, durationMs: 180_000, path: "3.m4a")

        XCTAssertEqual(SongAlphabet.indexAnchors([s1, s2, s3], title: \.title), ["#": 0, "A": 1, "Z": 2])

        let album = Album(id: negAlbumId, title: "departure", artist: "fat jon", artistId: negArtistId, songCount: 2, year: 2004)
        let trackURL = LibraryStore.thumbnailURL(for: s2, albumsById: [negAlbumId: album], albumCoverSong: [negAlbumId: s1])
        XCTAssertEqual(trackURL, s2.url, "Each track must use its own artwork URL so album lists match MiniPlayer and Now Playing")

        let actions = SongActions(
            toggleFavorite: { _ in },
            playNext: { _ in },
            addToQueue: { _ in },
            startRadio: { _ in },
            addToPlaylist: { _ in },
            share: { _ in },
            goToAlbum: { _ in },
            goToArtist: { _ in },
            deleteFromDevice: { _ in }
        )
        let menu = makeAppleMusicSongMenu(song: s1, actions: actions)
        let flattened = menu.children.flatMap { ($0 as? UIMenu)?.children ?? [$0] }.compactMap { $0 as? UIAction }
        XCTAssertTrue(flattened.contains { $0.title == L("Go to album") && $0.subtitle == "departure" })
        XCTAssertTrue(flattened.contains { $0.title == L("Go to artist") && $0.subtitle == "fat jon" })
        XCTAssertTrue(flattened.contains { $0.title == L("Share") })
    }

    func testNewLibraryCategoriesDurationAndRatingSortsAndHierarchy() {
        let required: [LibraryCategory] = [
            .foldersHierarchy, .genres, .years, .composers, .streams,
            .queue, .bookmarks, .topRated, .lowRated, .long
        ]
        for category in required {
            XCTAssertTrue(LibraryCategory.allCases.contains(category))
            XCTAssertFalse(category.title.isEmpty)
            XCTAssertFalse(category.icon.isEmpty)
        }
        XCTAssertEqual(LibraryCategory.topRated.defaultSort, .ratingDescending)
        XCTAssertEqual(LibraryCategory.lowRated.defaultSort, .ratingAscending)
        XCTAssertEqual(LibraryCategory.long.defaultSort, .durationDescending)
        XCTAssertEqual(LibraryCategory.years.defaultSort, .newestYear)

        let shortOneStar = Song(id: 1, title: "A", artist: "X", album: "Y", durationMs: 120_000, path: "/Music/Rock/A.flac", rating: 1)
        let longFiveStar = Song(id: 2, title: "B", artist: "X", album: "Y", durationMs: 420_000, path: "/Music/Rock/Live/B.flac", rating: 5)
        let midTwoStar = Song(id: 3, title: "C", artist: "X", album: "Y", durationMs: 240_000, path: "/Music/Jazz/C.flac", rating: 2)

        let byLength = SongBrowseRequest(songs: [shortOneStar, longFiveStar, midTwoStar], facts: [:], query: "", sort: .durationDescending).results()
        XCTAssertEqual(byLength.map(\.id), [2, 3, 1])

        let byTopRated = SongBrowseRequest(songs: [shortOneStar, longFiveStar, midTwoStar], facts: [:], query: "", sort: .ratingDescending).results()
        XCTAssertEqual(byTopRated.map(\.id), [2, 3, 1])

        let byLowRated = SongBrowseRequest(songs: [shortOneStar, longFiveStar, midTwoStar], facts: [:], query: "", sort: .ratingAscending).results()
        XCTAssertEqual(byLowRated.map(\.id), [1, 3, 2])

        let root = FolderHierarchyBuilder.commonRoot(of: [shortOneStar, longFiveStar, midTwoStar])
        XCTAssertEqual(root, "/Music")
        let level1 = FolderHierarchyBuilder.children(at: root, songs: [shortOneStar, longFiveStar, midTwoStar])
        XCTAssertEqual(level1.folders.map(\.name), ["Jazz", "Rock"])
        XCTAssertEqual(level1.folders.first { $0.name == "Rock" }?.recursiveSongCount, 2)
        XCTAssertEqual(level1.folders.first { $0.name == "Rock" }?.subfolderCount, 1)
    }

    @MainActor func testStreamsStoreParsingAndPersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("amp-streams-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let m3u = """
        #EXTM3U
        #EXTINF:-1,Lofi Beats
        https://stream.example.com/lofi.mp3
        """
        let pls = """
        [playlist]
        File1=https://radio.example.org:8000/live
        Title1=Jazz FM
        NumberOfEntries=1
        """

        let parsedM3U = StreamsStore.parsePlaylistText(m3u)
        XCTAssertEqual(parsedM3U.count, 1)
        XCTAssertEqual(parsedM3U[0].name, "Lofi Beats")

        let parsedPLS = StreamsStore.parsePlaylistText(pls)
        XCTAssertEqual(parsedPLS.count, 1)
        XCTAssertEqual(parsedPLS[0].name, "Jazz FM")

        let store = StreamsStore(store: JSONStore<[AudioStream]>(name: "streams.json", debounce: .milliseconds(10), folder: dir))
        XCTAssertEqual(store.importPlaylistText(m3u), 1)
        XCTAssertNil(store.add(name: "Bad", urlString: "not-a-url"))
        XCTAssertEqual(store.streams.count, 1)

        let reloaded = StreamsStore(store: JSONStore<[AudioStream]>(name: "streams.json", debounce: .milliseconds(10), folder: dir))
        XCTAssertEqual(reloaded.streams.map(\.name), ["Lofi Beats"])
    }

    @MainActor func testSelectableSearchFieldKeepsSingleLineHeightAndSelectsQueryOnFocus() async throws {
        var text = "age"
        var focused = false
        let view = SelectableSearchTextField(
            text: .init(get: { text }, set: { text = $0 }),
            prompt: "Search",
            identifier: "testSearch",
            isFocused: focused,
            onFocusChange: { focused = $0 },
            onSubmit: {}
        )
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { wScene -> UIWindow in
            let w = UIWindow(windowScene: wScene)
            w.frame = CGRect(x: 0, y: 0, width: 320, height: 120)
            return w
        } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 120))
        let host = UIHostingController(rootView: EmptyView())
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }

        let field = FocusableSearchTextField(frame: CGRect(x: 0, y: 0, width: 260, height: 30))
        field.font = .preferredFont(forTextStyle: .body)
        field.text = "age"
        field.setContentHuggingPriority(.required, for: .vertical)

        let compact = SelectableSearchTextField.measuredSize(for: .init(width: 260, height: nil)) { field.sizeThatFits($0) }
        XCTAssertLessThan(compact.height, 48)
        let infiniteProposal = SelectableSearchTextField.measuredSize(for: .init(width: .infinity, height: .infinity)) { field.sizeThatFits($0) }
        XCTAssertLessThan(infiniteProposal.height, 48)

        let coordinator = SelectableSearchTextField.Coordinator(view)
        field.delegate = coordinator
        field.pendingFocus = true
        host.view.addSubview(field)
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(field.isFirstResponder)
        XCTAssertTrue(focused)
        XCTAssertEqual(field.selectedTextRange.flatMap { field.text(in: $0) }, "age")
    }
}
