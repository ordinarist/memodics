import XCTest
@testable import MemodicsCore

final class EnglishVocabularyTests: XCTestCase {

    func testAcceptsLatinScriptEnglish() {
        for s in ["withdraw", "take into account", "naïve", "café", "cafe\u{301}", "co-operate",
                  "value→meaning mapping", "don't", "don\u{2BC}t", "signi\u{FB01}cant", "x2"] {
            XCTAssertTrue(EnglishVocabulary.isLatinScript(s), s)
        }
    }

    func testRejectsOtherScriptsAndLetterlessText() {
        for s in ["送信", "ステータス", "外す", "공부", "привет", "テストtest",
                  "\u{FF21}\u{FF30}\u{FF29}", "123", "→", "", "   "] {
            XCTAssertFalse(EnglishVocabulary.isLatinScript(s), s)
        }
    }

    func testItemNeedsBothLemmaAndSurfaceFormInLatinScript() {
        XCTAssertTrue(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "withdrew", lemma: "withdraw", meaning: "rút lại")))
        XCTAssertFalse(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "送信", lemma: "send", meaning: "gửi")))
        XCTAssertFalse(EnglishVocabulary.accepts(AnalyzedVocabulary(surfaceForm: "送信", lemma: "送信", meaning: "gửi")))
    }
}
