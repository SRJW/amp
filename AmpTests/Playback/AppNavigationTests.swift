import XCTest
@testable import Amp

final class AppNavigationTests: XCTestCase {
    @MainActor func testToolsKeepTheSearchAndPlayerContextUntilExplicitNavigation() {
        let router = AppRouter()
        XCTAssertEqual(router.section, .home)
        XCTAssertEqual(LibrarySection.allCases, [.home, .library, .settings, .search])
        router.activate(.search)
        router.open(.album(7))
        router.open(Tool.wifiTransfer)
        XCTAssertEqual(router.presentedTool, .wifiTransfer)
        XCTAssertEqual(router.section, .search)
        XCTAssertEqual(router.paths[.search]?.count, 1)
        router.presentedTool = nil
        XCTAssertEqual(router.paths[.search]?.count, 1)
        router.openPlayer()
        router.open(Tool.soundCapsule)
        router.presentedTool = nil
        XCTAssertTrue(router.showsNowPlaying)
        router.open(Tool.equalizer)
        XCTAssertEqual(router.presentedTool, .equalizer)
        XCTAssertTrue(router.showsNowPlaying)
        router.open(Tool.settings)
        XCTAssertEqual(router.section, .settings)
        XCTAssertFalse(router.showsNowPlaying)
        XCTAssertNil(router.presentedTool)
        router.open(Tool.equalizer)
        XCTAssertNil(router.presentedTool)
        XCTAssertEqual(router.paths[.settings]?.count, 1)
        router.activate(.library)
        XCTAssertFalse(router.showsNowPlaying)
        XCTAssertTrue(router.paths[.library]?.isEmpty == true)
    }

    @MainActor func testSectionSwitchesRetainSearchDetailsButLibraryAlwaysReturnsToRoot() {
        let router = AppRouter()
        router.activate(.search)
        router.open(.artist(9))
        router.activate(.home)
        router.activate(.search)
        XCTAssertEqual(router.paths[.search]?.count, 1)
        router.activate(.library)
        router.open(.allSongs)
        router.activate(.library)
        XCTAssertTrue(router.paths[.library]?.isEmpty == true)
    }

    @MainActor func testSettingsTabHostsSoundCapsuleAndReselectingReturnsToRoot() {
        let router = AppRouter()
        router.activate(.settings)
        XCTAssertEqual(router.section, .settings)
        router.open(.settingsPage(.soundCapsule))
        XCTAssertEqual(router.paths[.settings]?.count, 1)
        router.activate(.settings)
        XCTAssertTrue(router.paths[.settings]?.isEmpty == true)
    }

    @MainActor func testReselectingSearchFromArtistOrAlbumReturnsToSearchRoot() {
        let router = AppRouter()
        router.activate(.search)
        router.open(.artist(9))
        router.open(.album(14))
        XCTAssertEqual(router.paths[.search]?.count, 2)
        router.activate(.search)
        XCTAssertEqual(router.section, .search)
        XCTAssertTrue(router.paths[.search]?.isEmpty == true)
    }

    @MainActor func testPinnedLibraryItemAndGridColumnsPersist() {
        let settings = AppSettings()
        let originalPin = settings.pinnedLibraryItem
        let originalCols = settings.libraryGridColumns
        defer {
            settings.pinnedLibraryItem = originalPin
            settings.libraryGridColumns = originalCols
        }

        let item = PinnedLibraryItem(kind: .artist, id: 42)
        settings.togglePin(item)
        XCTAssertTrue(settings.isPinned(.artist, id: 42))
        settings.togglePin(item)
        XCTAssertNil(settings.pinnedLibraryItem)

        settings.libraryGridColumns = 3
        XCTAssertEqual(settings.libraryGridColumns, 3)
        settings.libraryGridColumns = 99
        XCTAssertEqual(settings.libraryGridColumns, 2)
    }
}
