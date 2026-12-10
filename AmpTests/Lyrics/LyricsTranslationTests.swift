@testable import Amp
import XCTest

final class LyricsTranslationTests: XCTestCase {
    func testStableHashIsDeterministic() {
        let a = LyricsTranslationStore.stableHash("Hello world\nSecond line")
        let b = LyricsTranslationStore.stableHash("Hello world\nSecond line")
        let c = LyricsTranslationStore.stableHash("Hello world\nDifferent line")
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testParseIndexedLinesRecoversLineNumbersAcrossSkippedBlankLines() {
        let raw = """
        [0] Hola mundo
        
        [2] Esta es la linea tres
        """
        let parsed = LyricsTranslationStore.parseIndexedLines(raw, expecting: [0, 1, 2])
        XCTAssertEqual(parsed[0], "Hola mundo")
        XCTAssertNil(parsed[1])
        XCTAssertEqual(parsed[2], "Esta es la linea tres")
    }

    @MainActor func testExplicitTargetLanguageOverridesSystem() {
        XCTAssertEqual(LyricsTranslationStore.resolvedLanguageCode(for: .spanish, detectedSource: "es"), "es")
        XCTAssertEqual(LyricsTranslationStore.resolvedLanguageCode(for: .japanese, detectedSource: "en"), "ja")
    }
}
