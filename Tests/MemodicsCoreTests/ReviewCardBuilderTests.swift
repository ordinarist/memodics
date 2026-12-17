import XCTest
@testable import MemodicsCore

final class ReviewCardBuilderTests: XCTestCase {

    // MARK: Fixtures

    private func item(_ id: Int64, _ lemma: String, _ type: VocabularyType, _ meaning: String,
                      cefr: CEFRLevel? = nil) -> VocabularyItem {
        VocabularyItem(id: id, lemma: lemma, type: type, meaning: meaning, translation: meaning,
                       lookupCount: 1, status: .learning,
                       firstSeenAt: Date(timeIntervalSince1970: 0),
                       lastSeenAt: Date(timeIntervalSince1970: 0), cefr: cefr)
    }

    private var phaseOut: VocabularyItem { item(1, "phase out", .phrasalVerb, "loại bỏ dần", cefr: .b2) }

    private var euContext: ReviewContext {
        ReviewContext(surfaceForm: "phase out",
                      text: "The EU plans to phase out coal power plants by 2030.",
                      sourceApplication: "Safari", contextualMeaning: "loại bỏ dần")
    }

    private var pool: [VocabularyItem] {
        [item(2, "step up", .phrasalVerb, "tăng cường đầu tư", cefr: .b2),
         item(3, "put off", .phrasalVerb, "trì hoãn", cefr: .b1),
         item(4, "back up", .phrasalVerb, "khuyến khích", cefr: .b2),
         item(5, "wind down", .phrasalVerb, "giảm dần hoạt động", cefr: .c1)]
    }

    // MARK: Modes

    func testBox1And2AreChoiceWithFourShuffledOptionsIncludingCorrectOnce() {
        let c = ReviewCardBuilder.build(item: phaseOut, box: 2, reviewCount: 0, contexts: [euContext],
                                        distractorPool: pool, seed: 42)
        XCTAssertEqual(c.mode, .choice)
        XCTAssertEqual(c.choices.count, 4)
        XCTAssertEqual(c.choices.filter { $0 == "loại bỏ dần" }.count, 1)
        XCTAssertEqual(c.choices[c.correctChoiceIndex!], "loại bỏ dần")
        XCTAssertEqual(c.sentence, ReviewSentence(before: "The EU plans to ", focus: "phase out",
                                                  after: " coal power plants by 2030."))
        XCTAssertEqual(c.sourceApplication, "Safari")
        XCTAssertNil(c.hint)
    }

    func testSameSeedSameOrderDifferentSeedCanDiffer() {
        func build(_ seed: UInt64) -> ReviewCardContent {
            ReviewCardBuilder.build(item: phaseOut, box: 1, reviewCount: 0, contexts: [euContext],
                                    distractorPool: pool, seed: seed)
        }
        XCTAssertEqual(build(42), build(42))
        XCTAssertTrue((1...20).contains { build(UInt64($0)).choices != build(42).choices })
    }

    func testFewerThanThreeDistractorsFallsBackToSelfGrade() {
        let c = ReviewCardBuilder.build(item: phaseOut, box: 1, reviewCount: 0, contexts: [euContext],
                                        distractorPool: Array(pool.prefix(2)), seed: 1)
        XCTAssertEqual(c.mode, .selfGrade)
        XCTAssertTrue(c.choices.isEmpty)
        XCTAssertNil(c.correctChoiceIndex)
        XCTAssertEqual(c.sentence?.focus, "phase out")
        XCTAssertEqual(c.meaning, "loại bỏ dần")
    }

    func testDistractorsPreferSameTypeThenNearestCEFRAndSkipDuplicateMeanings() {
        let target = item(1, "phase out", .phrasalVerb, "loại bỏ dần", cefr: .b2)
        let candidates = [
            item(2, "a1", .phrasalVerb, "a", cefr: .b2),
            item(3, "b1", .phrasalVerb, "b", cefr: .c2),
            item(4, "c1", .word, "c", cefr: .b2),
            item(5, "d1", .phrasalVerb, "Loại  bỏ dần ", cefr: .b1),
            item(6, "e1", .phrasalVerb, "a", cefr: .b2),
        ]
        XCTAssertEqual(Set(ReviewCardBuilder.distractors(for: target, excludingMeanings: ["loại bỏ dần"],
                                                         pool: candidates, count: 3, seed: 1)),
                       ["a", "b", "c"])
        // Same-type items fill the slots before the other-type one is considered.
        XCTAssertEqual(Set(ReviewCardBuilder.distractors(for: target, excludingMeanings: ["loại bỏ dần"],
                                                         pool: candidates, count: 2, seed: 1)),
                       ["a", "b"])
    }

    func testDistractorsSkipTheSameLemma() {
        let target = item(1, "Phase Out", .phrasalVerb, "loại bỏ dần")
        let candidates = [item(9, "phase out", .word, "khác hẳn"),
                          item(2, "step up", .phrasalVerb, "tăng cường")]
        XCTAssertEqual(ReviewCardBuilder.distractors(for: target, excludingMeanings: [],
                                                     pool: candidates, count: 3, seed: 1),
                       ["tăng cường"])
    }

    func testDistractorsDifferFromBothContextualAndStoredMeaning() {
        let bank = item(1, "bank", .word, "ngân hàng")
        let ctx = ReviewContext(surfaceForm: "bank", text: "She sat on the river bank.",
                                sourceApplication: nil, contextualMeaning: "bờ sông")
        let candidates = pool + [item(6, "financial", .word, "ngân hàng")]
        for seed in 1...10 {
            let c = ReviewCardBuilder.build(item: bank, box: 1, reviewCount: 0, contexts: [ctx],
                                            distractorPool: candidates, seed: UInt64(seed))
            XCTAssertEqual(c.mode, .choice)
            XCTAssertEqual(c.meaning, "bờ sông")
            XCTAssertFalse(c.choices.contains("ngân hàng"))
            XCTAssertEqual(c.choices.filter { $0 == "bờ sông" }.count, 1)
        }
    }

    // MARK: Typing

    func testBox3IsTypingWithBlankAndHint() {
        let c = ReviewCardBuilder.build(item: phaseOut, box: 3, reviewCount: 0, contexts: [euContext],
                                        distractorPool: pool, seed: 1)
        XCTAssertEqual(c.mode, .typing)
        XCTAssertEqual(c.sentence, ReviewSentence(before: "The EU plans to ", focus: "______",
                                                  after: " coal power plants by 2030."))
        XCTAssertEqual(c.hint, "loại bỏ dần · p… o…")
        XCTAssertEqual(c.acceptedAnswers, ["phase out"])
        XCTAssertTrue(c.choices.isEmpty)
        XCTAssertNil(c.correctChoiceIndex)
    }

    func testTypingWithoutLocatableTermShowsNoSentence() {
        let target = item(1, "take into account", .phrase, "cân nhắc")
        let ctx = ReviewContext(surfaceForm: "took into account", text: "Take it into account.",
                                sourceApplication: nil, contextualMeaning: nil)
        let c = ReviewCardBuilder.build(item: target, box: 4, reviewCount: 0, contexts: [ctx],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(c.mode, .typing)
        XCTAssertNil(c.sentence)
        XCTAssertEqual(c.hint, "cân nhắc · t… i… a…")
    }

    func testTypingHintUsesTheLocatedSurfaceForm() {
        let target = item(1, "withdraw", .word, "rút lui")
        let ctx = ReviewContext(surfaceForm: "withdrew", text: "He withdrew from the race.",
                                sourceApplication: nil, contextualMeaning: nil)
        let c = ReviewCardBuilder.build(item: target, box: 5, reviewCount: 0, contexts: [ctx],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(c.hint, "rút lui · w…")
        XCTAssertEqual(c.sentence?.focus, "______")
    }

    func testWordWithoutContextStillBuildsTypingCard() {
        let target = item(1, "ubiquitous", .word, "phổ biến khắp nơi")
        for contexts in [[], [ReviewContext(surfaceForm: "ubiquitous", text: nil,
                                            sourceApplication: nil, contextualMeaning: nil)]] {
            let c = ReviewCardBuilder.build(item: target, box: 3, reviewCount: 7, contexts: contexts,
                                            distractorPool: [], seed: 1)
            XCTAssertEqual(c.mode, .typing)
            XCTAssertNil(c.sentence)
            XCTAssertEqual(c.hint, "phổ biến khắp nơi · u…")
            XCTAssertEqual(c.meaning, "phổ biến khắp nơi")
            XCTAssertEqual(c.acceptedAnswers, ["ubiquitous"])
        }
    }

    // MARK: Contexts

    func testUsesContextualMeaningAndRotatesContexts() {
        let bank = item(1, "bank", .word, "ngân hàng")
        let river = ReviewContext(surfaceForm: "bank", text: "She sat on the river bank.",
                                  sourceApplication: "Safari", contextualMeaning: "bờ sông")
        let money = ReviewContext(surfaceForm: "bank", text: "He went to the bank.",
                                  sourceApplication: "Notes", contextualMeaning: "ngân hàng")
        let blank = ReviewContext(surfaceForm: "bank", text: nil, sourceApplication: nil, contextualMeaning: "ignored")
        let all = [river, blank, money]
        let first = ReviewCardBuilder.build(item: bank, box: 3, reviewCount: 0, contexts: all,
                                            distractorPool: [], seed: 1)
        let second = ReviewCardBuilder.build(item: bank, box: 3, reviewCount: 1, contexts: all,
                                             distractorPool: [], seed: 1)
        let third = ReviewCardBuilder.build(item: bank, box: 3, reviewCount: 2, contexts: all,
                                            distractorPool: [], seed: 1)
        XCTAssertEqual(first.meaning, "bờ sông")
        XCTAssertEqual(first.sourceApplication, "Safari")
        XCTAssertEqual(second.meaning, "ngân hàng")
        XCTAssertEqual(second.sourceApplication, "Notes")
        XCTAssertEqual(third.meaning, "bờ sông")
    }

    func testAcceptedAnswersIncludeSurfaceLemmaAndOtherSurfaces() {
        let target = item(1, "withdraw", .word, "rút")
        func ctx(_ surface: String) -> ReviewContext {
            ReviewContext(surfaceForm: surface, text: "They \(surface) it.", sourceApplication: nil,
                          contextualMeaning: nil)
        }
        let c = ReviewCardBuilder.build(item: target, box: 3, reviewCount: 0,
                                        contexts: [ctx("withdrew"), ctx("Withdrew"), ctx("withdrawn")],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(c.acceptedAnswers, ["withdrew", "withdraw", "withdrawn"])
    }

    func testChoiceWithoutLocatableTermShowsNoSentence() {
        let target = item(1, "take into account", .phrase, "cân nhắc")
        let long = String(repeating: "x", count: 350)
        let short = ReviewContext(surfaceForm: "took into account", text: "Take it into account.",
                                  sourceApplication: nil, contextualMeaning: nil)
        let c1 = ReviewCardBuilder.build(item: target, box: 1, reviewCount: 0, contexts: [short],
                                         distractorPool: pool, seed: 1)
        XCTAssertEqual(c1.mode, .choice)
        XCTAssertNil(c1.sentence)
        let c2 = ReviewCardBuilder.build(item: target, box: 1, reviewCount: 0,
                                         contexts: [ReviewContext(surfaceForm: "nope", text: long,
                                                                  sourceApplication: nil, contextualMeaning: nil)],
                                         distractorPool: pool, seed: 1)
        XCTAssertEqual(c2.mode, .choice)
        XCTAssertNil(c2.sentence)
    }

    func testSelfGradeWithoutLocatableTermShowsNoSentence() {
        let target = item(1, "take into account", .phrase, "cân nhắc")
        let ctx = ReviewContext(surfaceForm: "took into account", text: "Take it into account.",
                                sourceApplication: nil, contextualMeaning: nil)
        let c = ReviewCardBuilder.build(item: target, box: 2, reviewCount: 0, contexts: [ctx],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(c.mode, .selfGrade)
        XCTAssertNil(c.sentence)
    }

    // MARK: Robustness

    func testTypingBlanksEveryOccurrenceInExcerpt() {
        let ctx = ReviewContext(surfaceForm: "phase out", text: "Phase out coal, then phase out gas.",
                                sourceApplication: nil, contextualMeaning: nil)
        let c = ReviewCardBuilder.build(item: phaseOut, box: 3, reviewCount: 0, contexts: [ctx],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(c.sentence, ReviewSentence(before: "", focus: "______", after: " coal, then ______ gas."))
        XCTAssertEqual(c.hint, "loại bỏ dần · P… o…")

        // Whole words only, both sides of the focus.
        let bank = item(2, "bank", .word, "bờ")
        let banks = ReviewContext(surfaceForm: "bank", text: "The BANK of the bank, by the banks of a bank.",
                                  sourceApplication: nil, contextualMeaning: nil)
        let b = ReviewCardBuilder.build(item: bank, box: 4, reviewCount: 0, contexts: [banks],
                                        distractorPool: [], seed: 1)
        XCTAssertEqual(b.sentence, ReviewSentence(before: "The ", focus: "______",
                                                  after: " of the ______, by the banks of a ______."))
    }

    func testBlankContextualMeaningFallsBackToStoredMeaning() {
        for blankMeaning in ["", "   ", "\n"] {
            let ctx = ReviewContext(surfaceForm: "phase out", text: "The EU plans to phase out coal power plants by 2030.",
                                    sourceApplication: "Safari", contextualMeaning: blankMeaning)
            let choice = ReviewCardBuilder.build(item: phaseOut, box: 1, reviewCount: 0, contexts: [ctx],
                                                 distractorPool: pool, seed: 3)
            XCTAssertEqual(choice.meaning, "loại bỏ dần")
            XCTAssertEqual(choice.choices[choice.correctChoiceIndex!], "loại bỏ dần")
            XCTAssertFalse(choice.choices.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

            let typing = ReviewCardBuilder.build(item: phaseOut, box: 3, reviewCount: 0, contexts: [ctx],
                                                 distractorPool: pool, seed: 3)
            XCTAssertEqual(typing.hint, "loại bỏ dần · p… o…")
        }
    }

    func testNegativeReviewCountDoesNotTrap() {
        let c = ReviewCardBuilder.build(item: phaseOut, box: 3, reviewCount: -3, contexts: [euContext, euContext],
                                        distractorPool: pool, seed: 1)
        XCTAssertEqual(c.sentence?.focus, "______")
    }

    func testChoiceWithoutContextHasNoSentence() {
        let c = ReviewCardBuilder.build(item: phaseOut, box: 1, reviewCount: 0, contexts: [],
                                        distractorPool: pool, seed: 1)
        XCTAssertEqual(c.mode, .choice)
        XCTAssertNil(c.sentence)
        XCTAssertNil(c.sourceApplication)
        XCTAssertEqual(c.meaning, "loại bỏ dần")
    }

    // MARK: Excerpt

    func testExcerptPicksTheSentenceContainingTheTerm() {
        XCTAssertEqual(ReviewCardBuilder.excerpt(of: "First one. The EU will phase out coal. Last.",
                                                 around: "phase out"),
                       ReviewSentence(before: "The EU will ", focus: "phase out", after: " coal."))
    }

    func testExcerptMatchesWholeWordsCaseInsensitively() {
        XCTAssertEqual(ReviewCardBuilder.excerpt(of: "About it. Out we go.", around: "out"),
                       ReviewSentence(before: "", focus: "Out", after: " we go."))
    }

    func testExcerptReturnsNilWhenNotFoundOrTermEmpty() {
        XCTAssertNil(ReviewCardBuilder.excerpt(of: "Nothing here.", around: "phase out"))
        XCTAssertNil(ReviewCardBuilder.excerpt(of: "Nothing here.", around: "  "))
    }

    func testExcerptHandlesRegexMetacharacters() {
        XCTAssertEqual(ReviewCardBuilder.excerpt(of: "I write C++ daily.", around: "C++")?.focus, "C++")
        XCTAssertEqual(ReviewCardBuilder.excerpt(of: "Use it, e.g. here.", around: "e.g.")?.focus, "e.g.")
    }

    func testExcerptWithVietnameseAndEmojiText() {
        let text = "Tôi rất vui 😀 hôm nay. Chúng ta phải phase out 🚀 than đá. Hết rồi."
        let e = ReviewCardBuilder.excerpt(of: text, around: "phase out")
        XCTAssertEqual(e, ReviewSentence(before: "Chúng ta phải ", focus: "phase out", after: " 🚀 than đá."))
    }

    func testExcerptWindowsLongTextWithoutSentenceBreaksAroundEmoji() {
        let text = String(repeating: "từ 😀 ", count: 90) + "ubiquitous " + String(repeating: "từ 😀 ", count: 90)
        let e = ReviewCardBuilder.excerpt(of: text, around: "ubiquitous")!
        XCTAssertEqual(e.focus, "ubiquitous")
        XCTAssertLessThanOrEqual((e.before + e.focus + e.after).count, 302)
        XCTAssertTrue(e.before.hasPrefix("…"))
        XCTAssertTrue(e.after.hasSuffix("…"))
    }

    func testExcerptWindowsLongTextWithoutSentenceBreaks() {
        let text = String(repeating: "word ", count: 90) + "ubiquitous " + String(repeating: "word ", count: 90)
        let e = ReviewCardBuilder.excerpt(of: text, around: "ubiquitous")!
        XCTAssertEqual(e.focus, "ubiquitous")
        XCTAssertLessThanOrEqual((e.before + e.focus + e.after).count, 302)
        XCTAssertTrue(e.before.hasPrefix("…"))
        XCTAssertTrue(e.after.hasSuffix("…"))
    }

    func testExcerptWindowKeepsShortSideAndGivesSlackToTheOther() {
        let text = "ubiquitous " + String(repeating: "word ", count: 90)
        let e = ReviewCardBuilder.excerpt(of: text, around: "ubiquitous")!
        XCTAssertEqual(e.before, "")
        XCTAssertLessThanOrEqual((e.before + e.focus + e.after).count, 301)
        XCTAssertGreaterThan(e.after.count, 250)
    }

    // MARK: Hint & generator

    func testHintMasksEachWordAfterItsFirstCharacter() {
        XCTAssertEqual(ReviewCardBuilder.hint(meaning: "cân nhắc", answer: "take into account"),
                       "cân nhắc · t… i… a…")
        XCTAssertEqual(ReviewCardBuilder.hint(meaning: "x", answer: "Étude"), "x · É…")
    }

    func testSeededGeneratorIsDeterministic() {
        var a = SeededGenerator(seed: 7), b = SeededGenerator(seed: 7), c = SeededGenerator(seed: 8)
        XCTAssertEqual((0..<5).map { _ in a.next() }, (0..<5).map { _ in b.next() })
        var a2 = SeededGenerator(seed: 7)
        XCTAssertNotEqual(a2.next(), c.next())
    }
}
