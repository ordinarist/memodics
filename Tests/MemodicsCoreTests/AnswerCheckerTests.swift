import XCTest
@testable import MemodicsCore

final class AnswerCheckerTests: XCTestCase {
    func testExactAfterNormalizationIsCorrect() {
        XCTAssertEqual(AnswerChecker.check("  Phase   OUT. ", accepted: ["phase out"]), .correct)
        XCTAssertEqual(AnswerChecker.check("withdrawn", accepted: ["withdrew", "withdraw", "withdrawn"]), .correct)
    }
    func testOneTypoOnLongAnswerIsAlmost() {
        XCTAssertEqual(AnswerChecker.check("ubiquitus", accepted: ["ubiquitous"]), .almost(expected: "ubiquitous"))
    }
    func testTypoOnShortAnswerIsWrong() {
        XCTAssertEqual(AnswerChecker.check("rin", accepted: ["run"]), .wrong(expected: "run"))
    }
    func testSynonymIsWrong() {
        XCTAssertEqual(AnswerChecker.check("eliminate", accepted: ["phase out"]), .wrong(expected: "phase out"))
    }
    func testEmptyIsWrong() {
        XCTAssertEqual(AnswerChecker.check("   ", accepted: ["phase out"]), .wrong(expected: "phase out"))
    }
    func testEmptyAcceptedListIsWrongWithEmptyExpected() {
        XCTAssertEqual(AnswerChecker.check("anything", accepted: []), .wrong(expected: ""))
    }
    func testSuggestedResult() {
        XCTAssertEqual(AnswerVerdict.correct.suggestedResult, .remembered)
        XCTAssertEqual(AnswerVerdict.almost(expected: "x").suggestedResult, .remembered)
        XCTAssertEqual(AnswerVerdict.wrong(expected: "x").suggestedResult, .forgot)
    }
    // Review Focus
    func testNormalizesUnicodeCompositionAndSmartQuotes() {
        XCTAssertEqual(AnswerChecker.check("cafe\u{301}", accepted: ["café"]), .correct)
        XCTAssertEqual(AnswerChecker.check("don’t", accepted: ["don't"]), .correct)
    }
    func testNormalizeStripsTrailingPunctuationAndSmartDoubleQuotes() {
        XCTAssertEqual(AnswerChecker.normalize("  “Hello”, World!  "), "\"hello\", world")
        XCTAssertEqual(AnswerChecker.normalize("a;b:"), "a;b")
        XCTAssertEqual(AnswerChecker.normalize("x ‘y’"), "x 'y'")
    }
    func testEditDistance() {
        XCTAssertEqual(AnswerChecker.editDistance("", ""), 0)
        XCTAssertEqual(AnswerChecker.editDistance("abc", ""), 3)
        XCTAssertEqual(AnswerChecker.editDistance("kitten", "sitting"), 3)
        XCTAssertEqual(AnswerChecker.editDistance("ubiquitus", "ubiquitous"), 1)
    }
}
